import 'package:avdok/Global/Components/text_field_traversal.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('Tab moves only between typable text fields', (tester) async {
    final a = FocusNode(), b = FocusNode(), c = FocusNode(), ro = FocusNode();
    final side = FocusNode(), btn = FocusNode();
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => FocusTraversalGroup(
          policy: TextFieldTraversalPolicy(),
          child: child!,
        ),
        home: Scaffold(
          body: Row(
            children: [
              TextButton(
                focusNode: side,
                onPressed: () {},
                child: const Text('Sidebar'),
              ),
              Expanded(
                child: Column(
                  children: [
                    TextField(focusNode: a),
                    TextButton(
                      focusNode: btn,
                      onPressed: () {},
                      child: const Text('Btn'),
                    ),
                    TextField(focusNode: ro, readOnly: true),
                    TextField(focusNode: b),
                    TextField(focusNode: c),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );

    a.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(b.hasFocus, isTrue, reason: 'skips button and read-only field');
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(c.hasFocus, isTrue);
    // Past the last field it wraps to the first field, never the sidebar.
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(a.hasFocus, isTrue);
    expect(side.hasFocus, isFalse);
    // Shift+Tab goes back.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shift);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shift);
    await tester.pump();
    expect(c.hasFocus, isTrue);
  });
}
