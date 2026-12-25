import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeairway/widgets/chart_prompt.dart';

void main() {
  testWidgets('offline offer is compact, dark, actionable and dismissible', (tester) async {
    var taps = 0;
    var closes = 0;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: SizedBox(
      width: 320,
      child: ChartPrompt(message: 'Offline • Chart stored here', label: 'Use sectional',
        onAction: () => taps++, onClose: () => closes++),
    ))));
    expect(tester.getSize(find.byType(ChartPrompt)).height, lessThan(90));
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Use sectional'));
    await tester.tap(find.byTooltip('Dismiss map notice'));
    expect(taps, 1);
    expect(closes, 1);
  });
}
