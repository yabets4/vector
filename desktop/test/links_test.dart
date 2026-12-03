import 'package:esx_desktop/agent_view.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

List<TextSpan> _linkSpans(WidgetTester t) {
  final out = <TextSpan>[];
  for (final rt in t.widgetList<RichText>(find.byType(RichText))) {
    rt.text.visitChildren((s) {
      if (s is TextSpan && s.recognizer is TapGestureRecognizer && s.style?.decoration == TextDecoration.underline) out.add(s);
      return true;
    });
  }
  return out;
}

void main() {
  testWidgets('markdown, angle and bare links become tappable spans', (t) async {
    await t.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: SelectionArea(
          child: Md('See [the filing](https://esx.et/doc.pdf), <https://a.example/x> and https://b.example/y). Also www.c.example.'),
        ),
      ),
    ));
    final links = _linkSpans(t);
    expect(links.map((s) => s.text), ['the filing', 'https://a.example/x', 'https://b.example/y', 'www.c.example']);
    // No WidgetSpans: selection and Ctrl+C cover the links too.
    for (final rt in t.widgetList<RichText>(find.byType(RichText))) {
      rt.text.visitChildren((s) {
        expect(s, isNot(isA<WidgetSpan>()));
        return true;
      });
    }
  });
}
