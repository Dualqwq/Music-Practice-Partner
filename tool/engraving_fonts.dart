import 'package:flutter/services.dart';

// flutter_tester uses Ahem unless the packaged fonts are explicitly loaded.
Future<void> loadEngravingFonts() async {
  for (final entry in const {
    'Leland': ['Leland.otf'],
    'Bravura': ['Bravura.otf'],
    'Edwin': ['Edwin-Roman.otf', 'Edwin-Italic.otf'],
    'ScoreSong': ['SourceHanSerifCN-Medium.otf'],
  }.entries) {
    final loader = FontLoader(entry.key);
    for (final name in entry.value) {
      loader.addFont(rootBundle.load('assets/engraving/$name'));
    }
    await loader.load();
  }
}
