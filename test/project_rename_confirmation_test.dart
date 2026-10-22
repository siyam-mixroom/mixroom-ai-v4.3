import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/helpers/project_name_confirmation.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'duplicate rename confirms the collision-safe name before changing files',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'rename_confirmation_',
      );
      ProjectManager.setRootDirectoryForTesting(root);
      addTearDown(() async {
        ProjectManager.setRootDirectoryForTesting(null);
        await root.delete(recursive: true);
      });
      final source = await ProjectManager.createNewProjectDir(name: 'Current');
      await ProjectManager.createNewProjectDir(name: 'Taken');
      await ProjectManager.createNewProjectDir(name: 'Taken #1');
      final original = await ProjectManager.readProjectJson(source);
      await expectLater(
        ProjectManager.renameProject(
          source,
          'Taken',
          onNameConflict: (proposed) async {
            expect(proposed, 'Taken #2');
            expect(await source.exists(), isTrue);
            return false;
          },
        ),
        throwsA(isA<ProjectRenameCancelled>()),
      );
      expect(await ProjectManager.readProjectJson(source), original);
      final renamed = await ProjectManager.renameProject(
        source,
        'Taken',
        onNameConflict: (proposed) async {
          expect(proposed, 'Taken #2');
          return true;
        },
      );
      expect(await source.exists(), isFalse);
      expect(
        (await ProjectManager.readProjectJson(renamed))['name'],
        'Taken #2',
      );
    },
  );

  test('a conflicting project created during confirmation needs another confirmation', () async {
    final root = await Directory.systemTemp.createTemp('rename_race_');
    ProjectManager.setRootDirectoryForTesting(root);
    addTearDown(() async {
      ProjectManager.setRootDirectoryForTesting(null);
      await root.delete(recursive: true);
    });
    final source = await ProjectManager.createNewProjectDir(name: 'Current');
    await ProjectManager.createNewProjectDir(name: 'Taken');
    final proposals = <String>[];
    final renamed = await ProjectManager.renameProject(
      source,
      'Taken',
      onNameConflict: (name) async {
        proposals.add(name);
        if (proposals.length == 1)
          await ProjectManager.createNewProjectDir(name: name);
        return true;
      },
    );
    expect(proposals, ['Taken #1', 'Taken #2']);
    expect(
      (await ProjectManager.readProjectJson(
        Directory('${root.path}/Taken #1'),
      ))['name'],
      'Taken #1',
    );
    expect((await ProjectManager.readProjectJson(renamed))['name'], 'Taken #2');
  });

  testWidgets('duplicate confirmation offers Save Anyway and Cancel', (
    tester,
  ) async {
    bool? accepted;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              accepted = await confirmProjectNameConflict(context, 'Taken #2');
            },
            child: const Text('Rename'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Rename'));
    await tester.pumpAndSettle();
    expect(find.text('Save as “Taken #2” instead?'), findsOneWidget);
    expect(find.text('Save Anyway'), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(accepted, isFalse);
    await tester.tap(find.text('Rename'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save Anyway'));
    await tester.pumpAndSettle();
    expect(accepted, isTrue);
  });
}
