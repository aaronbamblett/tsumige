// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:material_ui/material_ui.dart';

void main() {
  runApp(const TsumigePhoneApp());
}

class TsumigePhoneApp extends StatelessWidget {
  const TsumigePhoneApp({super.key});

  @override
  Widget build(BuildContext context) {
    return const MaterialApp(
      title: 'Tsumige',
      home: Scaffold(
        backgroundColor: Colors.black,
        body: Center(
          child: Text('Tsumige', style: TextStyle(color: Colors.white)),
        ),
      ),
    );
  }
}
