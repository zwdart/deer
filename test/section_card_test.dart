import 'package:deer/ui/theme.dart';
import 'package:deer/ui/widgets/common.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('SectionCard hosts ListTile without ink assertion',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(
          brightness: Brightness.dark,
          platform: TargetPlatform.linux,
        ),
        home: Scaffold(
          body: SectionCard(
            child: ListTile(
              title: const Text('tile'),
              onTap: () {},
            ),
          ),
        ),
      ),
    );

    expect(tester.takeException(), isNull);
    expect(find.text('tile'), findsOneWidget);
  });
}
