import 'package:flutter/material.dart';

import 'theme.dart';
import 'screens/port_screen.dart';

void main() {
  runApp(MultiToolApp());
}

class MultiToolApp extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Моноблок КСЛ СМ3',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(Brightness.dark),
      home: const PortScreen(),
    );
  }
}