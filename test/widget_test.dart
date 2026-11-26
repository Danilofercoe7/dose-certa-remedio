// This is a basic Flutter widget test.
//
// To perform an interaction with a widget in your test, use the WidgetTester
// utility in the flutter_test package. For example, you can send tap and scroll
// gestures. You can also use WidgetTester to find child widgets in the widget
// tree, read text, and verify that the values of widget properties are correct.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce_flutter/hive_flutter.dart';

import 'package:remedio/main.dart';

void main() {
  test('preserva os créditos oficiais dos desenvolvedores', () {
    expect(AppCredits.developers, orderedEquals(['Danilo', 'Pietro', 'Erik', 'Eduarda']));
    expect(AppCredits.footer, 'Devs: Danilo • Pietro • Erik • Eduarda');
  });

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    Hive.init('${Directory.systemTemp.path}dose_certa_test');
    await AppDatabase.open();
    await AppDatabase.account.clear();
    await AppDatabase.medicines.clear();
    await AppDatabase.doses.clear();
  });

  testWidgets('cria conta e abre o cadastro sem dados fictícios', (
    tester,
  ) async {
    await tester.pumpWidget(const DoseCertaApp());
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('Bem-vinda ao Dose Certa'), findsOneWidget);
    await tester.ensureVisible(find.text('Ainda não tenho uma conta'));
    await tester.tap(find.text('Ainda não tenho uma conta'));
    await tester.enterText(find.byType(TextFormField).at(0), 'usuario_teste');
    await tester.enterText(find.byType(TextFormField).at(1), '123456');
    await tester.enterText(find.byType(TextFormField).at(2), '123456');
    await tester.ensureVisible(find.text('Criar minha conta'));
    await tester.tap(find.text('Criar minha conta'));
    await tester.pump(const Duration(seconds: 1));

    expect(AppDatabase.account.get('username'), 'usuario_teste');
    await tester.pumpWidget(const MaterialApp(home: HomePage()));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Cadastre um remédio para começar.'), findsOneWidget);
  });

  testWidgets('salva um remédio sem disparar erro ao clicar em salvar', (
    tester,
  ) async {
    await AppDatabase.account.clear();
    await AppDatabase.medicines.clear();
    await AppDatabase.doses.clear();
    await AppDatabase.shopping.clear();
    await AppDatabase.account.put('usernames', ['usuario_teste']);
    await AppDatabase.setActiveUser({
      'username': 'usuario_teste',
      'name': 'usuario_teste',
      'password': '123456',
      'dark_mode': false,
      'reminders': true,
    });

    await tester.pumpWidget(const MaterialApp(home: HomePage()));
    await tester.pump(const Duration(milliseconds: 100));

    await tester.tap(find.text('Cadastrar primeiro remédio'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextFormField).at(0), 'Paracetamol');
    await tester.enterText(find.byType(TextFormField).at(1), '500mg');
    await tester.enterText(find.byType(TextFormField).at(2), '2');
    await tester.enterText(find.byType(TextFormField).at(3), '10');
    await tester.enterText(find.byType(TextFormField).at(4), '1');

    await tester.tap(find.byType(ExpansionTile));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Selecionar').first);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Salvar remédio'));
    await tester.pumpAndSettle();

    expect(find.text('Paracetamol'), findsOneWidget);
  });
}
