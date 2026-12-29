// A reminders app without a screen: sign in with a code by email, save a reminder, read them back.
//
// It works with the backend that yourglobal.store makes for a new app. Fill in your own store and
// app, then: dart run example/main.dart
import 'dart:io';

import 'package:yourglobal_app/yourglobal_app.dart';

Future<void> main() async {
  final backend = AppBackend(
    handle: 'your-store', // the first part of your store's address
    app: 'reminders', // your app's SKU
    storage: MemoryStorage(), // in an app: secure storage, so that the user stays signed in
  );

  stdout.write('Your email address: ');
  final email = stdin.readLineSync()!;
  await backend.startEmailSignIn(email);
  stdout.write('The code we sent you: ');
  final session = await backend.verifyEmailCode(email, stdin.readLineSync()!);
  stdout.writeln('Signed in as ${session.email}.');

  // `state.reminders` in backend.yaml. Each user has their own.
  final reminders = backend.state('reminders', StateOwner.user);
  final due = DateTime.now().toUtc().add(const Duration(minutes: 10));
  await reminders.put('milk', {'title': 'Buy milk', 'due': due.toIso8601String()});
  for (final item in (await reminders.list()).items) {
    stdout.writeln('${item.key}: ${item.value}');
  }
  backend.close();
}
