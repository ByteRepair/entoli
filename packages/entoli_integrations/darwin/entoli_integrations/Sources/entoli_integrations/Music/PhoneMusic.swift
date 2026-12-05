#if os(iOS)
  import MediaPlayer
  import UIKit

  /// The system music player and the device's library, through MediaPlayer:
  /// what the Music app plays, and the songs, albums and playlists synced to
  /// the device.
  final class PhoneMusic: AppleMusicApi {
    private var player: MPMusicPlayerController { .systemMusicPlayer }

    func access() throws -> AppleMusicAccess { Self.access(MPMediaLibrary.authorizationStatus()) }

    func requestAccess(completion: @escaping (Result<AppleMusicAccess, Error>) -> Void) {
      MPMediaLibrary.requestAuthorization { status in
        DispatchQueue.main.async { completion(.success(Self.access(status))) }
      }
    }

    func openSystemSettings() throws {
      if let url = URL(string: UIApplication.openSettingsURLString) {
        UIApplication.shared.open(url)
      }
    }

    func nowPlaying(completion: @escaping (Result<AppleNowPlaying?, Error>) -> Void) {
      guard let item = player.nowPlayingItem else { return completion(.success(nil)) }
      let state: AppleMusicState =
        switch player.playbackState {
        case .playing, .seekingForward, .seekingBackward: .playing
        case .paused, .interrupted: .paused
        default: .stopped
        }
      completion(
        .success(
          AppleNowPlaying(
            title: item.title, artist: item.artist, album: item.albumTitle, state: state,
            positionSeconds: player.currentPlaybackTime,
            durationSeconds: item.playbackDuration,
            shuffle: player.shuffleMode != .off)))
    }

    func command(
      command: AppleMusicCommand, positionSeconds: Double?, on: Bool?,
      completion: @escaping (Result<Void, Error>) -> Void
    ) {
      switch command {
      case .play: player.play()
      case .pause: player.pause()
      case .next: player.skipToNextItem()
      case .previous: player.skipToPreviousItem()
      case .seek: player.currentPlaybackTime = positionSeconds ?? 0
      case .shuffle: player.shuffleMode = on == true ? .songs : .off
      }
      completion(.success(()))
    }

    func search(
      query: String, kinds: [AppleMusicKind], limit: Int64,
      completion: @escaping (Result<[AppleMusicItem], Error>) -> Void
    ) {
      DispatchQueue.global(qos: .userInitiated).async {
        var items: [AppleMusicItem] = []
        if kinds.contains(.song) { items += Self.songs(matching: query) }
        if kinds.contains(.album) { items += Self.albums(matching: query) }
        if kinds.contains(.playlist) { items += Self.playlists(matching: query) }
        let found = Array(items.prefix(Int(limit)))
        DispatchQueue.main.async { completion(.success(found)) }
      }
    }

    func item(id: String, completion: @escaping (Result<AppleMusicItem, Error>) -> Void) {
      guard let query = Self.query(id),
        let item = Self.items(query, kind: Self.kind(id)!).first
      else {
        return completion(.failure(Self.unknown(id)))
      }
      completion(.success(item))
    }

    func playItem(id: String, completion: @escaping (Result<Void, Error>) -> Void) {
      guard let query = Self.query(id) else { return completion(.failure(Self.unknown(id))) }
      player.setQueue(with: query)
      player.play()
      completion(.success(()))
    }

    /// A playlist by that name, then an album, then a song.
    func playQuery(query: String, completion: @escaping (Result<Void, Error>) -> Void) {
      let best =
        Self.playlists(matching: query).first ?? Self.albums(matching: query).first
        ?? Self.songs(matching: query).first
      guard let best else {
        return completion(
          .failure(
            AppleMusicError(
              code: "music", message: "Nothing in the library matches “\(query)”.",
              details: nil)))
      }
      playItem(id: best.id, completion: completion)
    }

    // An id is the kind and the persistent ID: `song:123`, `album:456`.

    private static func kind(_ id: String) -> AppleMusicKind? {
      switch id.split(separator: ":").first {
      case "song": .song
      case "album": .album
      case "playlist": .playlist
      default: nil
      }
    }

    /// The query that plays [id].
    private static func query(_ id: String) -> MPMediaQuery? {
      let parts = id.split(separator: ":", maxSplits: 1)
      guard parts.count == 2, let pid = UInt64(parts[1]), let kind = kind(id) else { return nil }
      let (query, property): (MPMediaQuery, String) =
        switch kind {
        case .song: (.songs(), MPMediaItemPropertyPersistentID)
        case .album: (.albums(), MPMediaItemPropertyAlbumPersistentID)
        case .playlist: (.playlists(), MPMediaPlaylistPropertyPersistentID)
        }
      query.addFilterPredicate(
        MPMediaPropertyPredicate(value: NSNumber(value: pid), forProperty: property))
      return query
    }

    private static func songs(matching text: String) -> [AppleMusicItem] {
      var seen = Set<UInt64>()
      return [MPMediaItemPropertyTitle, MPMediaItemPropertyArtist].flatMap { property in
        let query = MPMediaQuery.songs()
        query.addFilterPredicate(
          MPMediaPropertyPredicate(value: text, forProperty: property, comparisonType: .contains))
        return items(query, kind: .song)
      }.filter { seen.insert(UInt64($0.id.split(separator: ":")[1]) ?? 0).inserted }
    }

    private static func albums(matching text: String) -> [AppleMusicItem] {
      let query = MPMediaQuery.albums()
      query.addFilterPredicate(
        MPMediaPropertyPredicate(
          value: text, forProperty: MPMediaItemPropertyAlbumTitle, comparisonType: .contains))
      return items(query, kind: .album)
    }

    private static func playlists(matching text: String) -> [AppleMusicItem] {
      let query = MPMediaQuery.playlists()
      query.addFilterPredicate(
        MPMediaPropertyPredicate(
          value: text, forProperty: MPMediaPlaylistPropertyName, comparisonType: .contains))
      return items(query, kind: .playlist)
    }

    private static func items(_ query: MPMediaQuery, kind: AppleMusicKind) -> [AppleMusicItem] {
      switch kind {
      case .song:
        return (query.items ?? []).map {
          AppleMusicItem(
            id: "song:\($0.persistentID)", kind: .song, title: $0.title ?? "",
            artist: $0.artist, album: $0.albumTitle)
        }
      case .album:
        return (query.collections ?? []).compactMap { album in
          guard let item = album.representativeItem else { return nil }
          return AppleMusicItem(
            id: "album:\(item.albumPersistentID)", kind: .album, title: item.albumTitle ?? "",
            artist: item.albumArtist ?? item.artist, album: nil)
        }
      case .playlist:
        return (query.collections as? [MPMediaPlaylist] ?? []).map {
          AppleMusicItem(
            id: "playlist:\($0.persistentID)", kind: .playlist, title: $0.name ?? "",
            artist: nil, album: nil)
        }
      }
    }

    private static func unknown(_ id: String) -> AppleMusicError {
      AppleMusicError(code: "music", message: "Nothing has the id \(id).", details: nil)
    }

    private static func access(_ status: MPMediaLibraryAuthorizationStatus) -> AppleMusicAccess {
      switch status {
      case .authorized: .granted
      case .notDetermined: .notAsked
      case .restricted: .restricted
      case .denied: .denied
      @unknown default: .denied
      }
    }
  }
#endif
