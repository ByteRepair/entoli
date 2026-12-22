import "download.dart";
import "installable.dart";
import "l10n/translation.dart";
import "local_model.dart";

/// Where a downloaded model is kept; **not under the data directory**, since
/// `backup.dart` zips that directory whole — a model there would put a gigabyte
/// in every export, and a restore would carry it between machines.
abstract class LocalModelStore {
  const LocalModelStore();

  /// The ids that are installed and whole, read again from disk; [install]
  /// writes its marker last, so a killed download is not one.
  Future<Set<String>> installed();

  /// Every model on disk, whatever it was fetched from; synchronous because
  /// starting the server and listing the pickers need it so, and kept in step
  /// by [install] and [delete] rather than read for every ask.
  List<DownloadedModel> downloadedSync();

  DownloadedModel? downloadedOfSync(String id) {
    for (final model in downloadedSync()) {
      if (model.id == id) return model;
    }
    return null;
  }

  /// Fetch [model], reporting as it goes; **cancelling the subscription cancels
  /// the download** and leaves nothing behind. The stream closes when it is
  /// installed and errors if it cannot be. There is no unpacking phase, unlike
  /// the other two catalogs.
  Stream<DownloadProgress> install(LocalModel model);

  /// By id rather than by [LocalModel]: a model the catalog has dropped is still
  /// the gigabytes it always was.
  Future<void> delete(String id);
}

/// A text model as a catalogue row, kept in [store]; once on disk its facts are
/// the file's own.
class InstallableLocalModel implements Installable {
  const InstallableLocalModel(this.model, this.store);

  final LocalModel model;
  final LocalModelStore store;

  @override
  String get id => model.id;

  @override
  String get name => model.name.isEmpty ? model.id : model.name;

  @override
  int get bytes => model.bytes ?? 0;

  @override
  ModelFacts get facts => switch (store.downloadedOfSync(id)) {
    final DownloadedModel d => (
      parameters: d.parameters,
      languages: null,
      bytes: d.bytes,
      quantisation: d.quantisation,
      context: d.contextLength,
      voices: null,
      licence: d.licence,
    ),
    null => (
      parameters: model.parameters,
      languages: null,
      bytes: model.bytes,
      quantisation: null,
      context: null,
      voices: null,
      licence: model.licence,
    ),
  };

  @override
  Phrase? get note => null;

  @override
  bool get multilingual => false;

  @override
  Stream<DownloadProgress> install() => store.install(model);

  @override
  Future<void> delete() => store.delete(id);
}

/// The store where there is no engine: nothing that could run a model, so
/// nowhere to put one.
class UnavailableLocalModelStore extends LocalModelStore {
  const UnavailableLocalModelStore();

  @override
  Future<Set<String>> installed() async => const {};

  @override
  List<DownloadedModel> downloadedSync() => const [];

  @override
  Stream<DownloadProgress> install(LocalModel model) =>
      Stream.error(UnsupportedError("A model cannot be downloaded here."));

  @override
  Future<void> delete(String id) async {}
}
