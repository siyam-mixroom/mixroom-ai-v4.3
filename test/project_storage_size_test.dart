import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/project_storage_size.dart';

void main() {
  test('device storage counts nested media and versions without following links', () async {
    final root = await Directory.systemTemp.createTemp('project_storage_');
    addTearDown(() => root.delete(recursive: true));
    final project = await Directory('${root.path}/project').create();
    await File('${project.path}/project.json').writeAsBytes([1, 2, 3]);
    final versions = await Directory('${project.path}/versions').create();
    await File('${versions.path}/snapshot').writeAsBytes([4, 5]);
    final external = await File('${root.path}/external.wav').writeAsBytes([6, 7, 8, 9]);
    await Link('${project.path}/linked.wav').create(external.path);
    await Link('${project.path}/loop').create(project.path);

    expect(await projectStorageSize(project), 5);
  });

  test('missing directory reports unavailable rather than zero', () async {
    final root = await Directory.systemTemp.createTemp('project_storage_');
    addTearDown(() => root.delete(recursive: true));
    expect(await projectStorageSize(Directory('${root.path}/missing')), isNull);
  });
}
