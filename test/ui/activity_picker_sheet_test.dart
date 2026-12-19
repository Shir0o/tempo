import 'dart:ui' show Tristate;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tempo/data/models/models.dart';
import 'package:tempo/ui/history/activity_picker_sheet.dart';

void main() {
  testWidgets('current Activity tile is selected; tap pops the pick', (
    tester,
  ) async {
    final acts = [
      for (final n in ['Reading', 'Walk'])
        Activity(
          id: n,
          name: n,
          colorHex: '#FFB27A',
          createdAtEpochMs: 0,
          updatedAtEpochMs: 0,
        ),
    ];
    Activity? picked;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => picked = await showActivityPicker(
              context,
              activities: acts,
              categories: const [],
              suggestions: const [],
              currentId: 'Walk',
              subtitle: 'x',
              aroundLabel: 'Around 10:00',
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    final sem = tester.getSemantics(find.bySemanticsLabel('Walk, current'));
    expect(sem.flagsCollection.isSelected, Tristate.isTrue);
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);

    await tester.tap(find.text('Reading'));
    await tester.pumpAndSettle();
    expect(picked?.id, 'Reading');
  });
}
