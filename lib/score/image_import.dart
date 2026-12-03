import 'dart:io';

import '../audio/device.dart';

/// Android's picker already supplies private temporary copies. Desktop files and
/// library originals can move while recognition is running, so pin their bytes.
Future<T> withScoreImages<T>(
  List<ImportedFile> sources,
  Future<T> Function(List<ImportedFile> files) use,
) async {
  Directory? scratch;
  try {
    final files = <ImportedFile>[];
    for (final source in sources) {
      if (source.temporary) {
        files.add(source);
        continue;
      }
      scratch ??= await Directory.systemTemp.createTemp('qindazi-ocr-');
      final copy = await File(
        source.path,
      ).copy('${scratch.path}/${files.length}');
      files.add(ImportedFile(copy.path, source.name));
    }
    return await use(files);
  } finally {
    if (scratch != null) await scratch.delete(recursive: true);
  }
}
