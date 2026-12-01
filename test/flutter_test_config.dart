import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Charge la vraie police Poppins : les tests de mise en page mesurent comme sur un téléphone.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  TestWidgetsFlutterBinding.ensureInitialized();
  final loader = FontLoader('packages/livras_adresse/Poppins');
  for (final weight in const ['Regular', 'Medium', 'SemiBold']) {
    loader.addFont(Future.value(ByteData.sublistView(File('fonts/Poppins-$weight.ttf').readAsBytesSync())));
  }
  await loader.load();
  await testMain();
}
