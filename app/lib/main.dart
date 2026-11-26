import 'package:flutter/material.dart';
import 'package:pdfrx/pdfrx.dart';

import 'core/reader.dart';
import 'core/store.dart';
import 'ui/home.dart';
import 'ui/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await pdfrxFlutterInitialize();
  final store = Store();
  await store.init();
  final reader = ReaderController(store);
  runApp(WordReaderApp(reader: reader));
  await reader.restore(); // brings back the last text / PDF / position
}

class WordReaderApp extends StatelessWidget {
  const WordReaderApp({super.key, required this.reader});
  final ReaderController reader;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Word Reader',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      home: HomeScreen(reader: reader),
    );
  }
}
