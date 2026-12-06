#if os(macOS)
  import AppKit

  /// Music.app over Apple Events. Each handler checks the app is running
  /// before it reads, so asking what is on never starts Music. Albums are not
  /// searched: Music.app can play a track or a playlist, never an album, short
  /// of making a playlist in the user's library.
  final class MacMusic: AppleMusicApi {
    private let automation = Automation("com.apple.Music")
    private let script = Script(
      #"""
      on nowplaying()
        if application "Music" is not running then return {"stopped"}
        tell application "Music"
          set playerState to player state as text
          if playerState is "stopped" then return {playerState}
          -- Paused on an emptied queue, or on a source with no track.
          try
            set t to current track
          on error
            return {playerState}
          end try
          return {playerState, name of t, artist of t, album of t, player position, duration of t, shuffle enabled}
        end tell
      end nowplaying

      on control(cmd, pos, sh)
        tell application "Music"
          if cmd is "play" then
            play
          else if cmd is "pause" then
            pause
          else if cmd is "next" then
            next track
          else if cmd is "previous" then
            previous track
          else if cmd is "seek" then
            set player position to pos
          else if cmd is "shuffle" then
            set shuffle enabled to sh
          end if
        end tell
      end control

      on searchlibrary(q, wantSongs, wantPlaylists, lim)
        set out to {}
        tell application "Music"
          if wantSongs then
            -- No match may be missing value rather than {}.
            set found to search library playlist 1 for q only songs
            if found is not missing value then
              repeat with t in found
                if (count of out) ≥ lim then exit repeat
                set end of out to {"song", persistent ID of t, name of t, artist of t, album of t}
              end repeat
            end if
          end if
          if wantPlaylists then
            repeat with p in (user playlists whose name contains q)
              if (count of out) ≥ lim then exit repeat
              set end of out to {"playlist", persistent ID of p, name of p, "", ""}
            end repeat
          end if
        end tell
        return out
      end searchlibrary

      on describeitem(itemKind, pid)
        tell application "Music"
          if itemKind is "song" then
            set t to first track of library playlist 1 whose persistent ID is pid
            return {"song", pid, name of t, artist of t, album of t}
          else
            set p to first playlist whose persistent ID is pid
            return {"playlist", pid, name of p, "", ""}
          end if
        end tell
      end describeitem

      on playitem(itemKind, pid)
        tell application "Music"
          if itemKind is "song" then
            play (first track of library playlist 1 whose persistent ID is pid)
          else
            play (first playlist whose persistent ID is pid)
          end if
        end tell
      end playitem

      on playquery(q)
        tell application "Music"
          set matches to (user playlists whose name is q)
          if matches is not {} then
            play item 1 of matches
            return true
          end if
          set found to search library playlist 1 for q
          if found is missing value or found is {} then return false
          play item 1 of found
          return true
        end tell
      end playquery
      """#)

    func access() throws -> AppleMusicAccess { Self.access(automation.access()) }

    func requestAccess(completion: @escaping (Result<AppleMusicAccess, Error>) -> Void) {
      automation.request { completion(.success(Self.access($0))) }
    }

    func openSystemSettings() throws { Automation.openSettings() }

    func nowPlaying(completion: @escaping (Result<AppleNowPlaying?, Error>) -> Void) {
      script.call("nowplaying") { result in
        completion(
          result.map { reply in
            let fields = reply.items
            let state: AppleMusicState =
              switch fields.first?.stringValue {
              case "playing": .playing
              case "paused": .paused
              default: .stopped
              }
            guard fields.count >= 7 else { return nil }
            return AppleNowPlaying(
              title: fields[1].text, artist: fields[2].text, album: fields[3].text,
              state: state, positionSeconds: fields[4].doubleValue,
              durationSeconds: fields[5].doubleValue, shuffle: fields[6].booleanValue)
          })
      }
    }

    func command(
      command: AppleMusicCommand, positionSeconds: Double?, on: Bool?,
      completion: @escaping (Result<Void, Error>) -> Void
    ) {
      let name =
        switch command {
        case .play: "play"
        case .pause: "pause"
        case .next: "next"
        case .previous: "previous"
        case .seek: "seek"
        case .shuffle: "shuffle"
        }
      script.call(
        "control",
        [
          NSAppleEventDescriptor(string: name),
          NSAppleEventDescriptor(double: positionSeconds ?? 0),
          NSAppleEventDescriptor(boolean: on ?? false),
        ]
      ) { completion($0.map { _ in () }) }
    }

    func search(
      query: String, kinds: [AppleMusicKind], limit: Int64,
      completion: @escaping (Result<[AppleMusicItem], Error>) -> Void
    ) {
      script.call(
        "searchlibrary",
        [
          NSAppleEventDescriptor(string: query),
          NSAppleEventDescriptor(boolean: kinds.contains(.song)),
          NSAppleEventDescriptor(boolean: kinds.contains(.playlist)),
          NSAppleEventDescriptor(int32: Int32(limit)),
        ]
      ) { completion($0.map { $0.items.compactMap(Self.item) }) }
    }

    func item(id: String, completion: @escaping (Result<AppleMusicItem, Error>) -> Void) {
      guard let (kind, pid) = Self.parse(id) else {
        return completion(.failure(Self.unknown(id)))
      }
      script.call(
        "describeitem", [NSAppleEventDescriptor(string: kind), NSAppleEventDescriptor(string: pid)]
      ) { result in
        completion(
          result.flatMap { Self.item($0).map(Result.success) ?? .failure(Self.unknown(id)) })
      }
    }

    func playItem(id: String, completion: @escaping (Result<Void, Error>) -> Void) {
      guard let (kind, pid) = Self.parse(id) else {
        return completion(.failure(Self.unknown(id)))
      }
      script.call(
        "playitem", [NSAppleEventDescriptor(string: kind), NSAppleEventDescriptor(string: pid)]
      ) { completion($0.map { _ in () }) }
    }

    func playQuery(query: String, completion: @escaping (Result<Void, Error>) -> Void) {
      script.call("playquery", [NSAppleEventDescriptor(string: query)]) { result in
        completion(
          result.flatMap {
            $0.booleanValue
              ? .success(())
              : .failure(AppleMusicError(
                code: "music", message: "Nothing in the library matches “\(query)”.",
                details: nil))
          })
      }
    }

    /// `song:<persistent ID>` or `playlist:<persistent ID>`.
    private static func parse(_ id: String) -> (String, String)? {
      let parts = id.split(separator: ":", maxSplits: 1).map(String.init)
      guard parts.count == 2, ["song", "playlist"].contains(parts[0]) else { return nil }
      return (parts[0], parts[1])
    }

    private static func item(_ row: NSAppleEventDescriptor) -> AppleMusicItem? {
      let f = row.items
      guard f.count == 5, let kind = f[0].stringValue, let pid = f[1].stringValue else {
        return nil
      }
      return AppleMusicItem(
        id: "\(kind):\(pid)", kind: kind == "song" ? .song : .playlist,
        title: f[2].text ?? "", artist: f[3].text, album: f[4].text)
    }

    private static func unknown(_ id: String) -> AppleMusicError {
      AppleMusicError(code: "music", message: "Nothing has the id \(id).", details: nil)
    }

    private static func access(_ access: Automation.Access) -> AppleMusicAccess {
      switch access {
      case .granted: .granted
      case .notAsked: .notAsked
      case .denied: .denied
      }
    }
  }
#endif
