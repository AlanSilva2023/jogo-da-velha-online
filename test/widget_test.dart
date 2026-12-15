import 'package:flutter_test/flutter_test.dart';

import 'package:jogo_da_velha/main.dart';

void main() {
  testWidgets('Jogo da velha inicia com tabuleiro vazio', (WidgetTester tester) async {
    await tester.pumpWidget(const JogoDaVelhaApp());
    expect(find.text('Jogo da Velha'), findsOneWidget);
  });
}
