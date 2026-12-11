import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_scene/scene.dart';
import 'package:flutter_scene_vrm/flutter_scene_vrm.dart';
import 'package:flutter_test/flutter_test.dart';

/// Builds the engine tree flutter_scene's importer produces for [json]:
/// a synthesized root whose children are the default scene's roots, with one
/// node per glTF node in source child order.
Node _importLikeTree(Map<String, Object?> json) {
  final gltfNodes = (json['nodes'] as List).cast<Map>();
  final engine = [
    for (var i = 0; i < gltfNodes.length; i++)
      Node(name: gltfNodes[i]['name'] as String? ?? 'node_$i'),
  ];
  for (var i = 0; i < gltfNodes.length; i++) {
    for (final child in (gltfNodes[i]['children'] as List? ?? const [])) {
      engine[i].add(engine[child as int]);
    }
  }
  final root = Node(name: 'root');
  final scenes = (json['scenes'] as List).cast<Map>();
  for (final index in scenes[json['scene'] as int? ?? 0]['nodes'] as List) {
    root.add(engine[index as int]);
  }
  return root;
}

Map<String, Object?> _glbJson(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  final length = data.getUint32(12, Endian.little);
  return (jsonDecode(utf8.decode(bytes.sublist(20, 20 + length))) as Map)
      .cast<String, Object?>();
}

void main() {
  test(
    'maps every glTF node of the sample VRM to the matching engine node',
    () {
      final bytes = File(
        '../../assets/vrm/models/VRM1_Constraint_Twist_Sample.vrm',
      ).readAsBytesSync();
      final json = _glbJson(bytes);
      final document = VrmDocument.fromGlbBytes(bytes);
      final gltfNodes = (json['nodes'] as List).cast<Map>();

      final mapped = VrmAvatar.mapSourceNodes(document, _importLikeTree(json));

      expect(document.sceneRootNodes, isNotEmpty);
      expect(mapped.length, gltfNodes.length);
      for (final entry in mapped.entries) {
        expect(
          entry.value.name,
          gltfNodes[entry.key]['name'] as String? ?? 'node_${entry.key}',
        );
      }
      for (final entry in document.humanoidBones.entries) {
        expect(mapped[entry.value], isNotNull, reason: entry.key);
      }
      for (final expression in document.expressions.values) {
        for (final bind in expression.morphTargetBinds) {
          expect(mapped[bind.node], isNotNull, reason: expression.name);
        }
      }
    },
  );

  test('stops at engine children the source tree does not describe', () {
    final document = VrmDocument(
      meta: const VrmMeta(
        name: 't',
        version: '',
        authors: [],
        licenseUrl: null,
      ),
      expressions: const {},
      humanoidBones: const {},
      hasMToon: false,
      hasSpringBone: false,
      hasNodeConstraint: false,
      nodeChildren: const [
        [1],
        [],
      ],
      sceneRootNodes: const [0],
    );
    final child = Node(name: 'b');
    final extra = Node(name: 'added later');
    final top = Node(name: 'a')
      ..add(child)
      ..add(extra);
    final root = Node(name: 'root')..add(top);

    final mapped = VrmAvatar.mapSourceNodes(document, root);

    expect(mapped, {0: top, 1: child});
  });
}
