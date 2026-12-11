import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;

import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart';

import 'vrm_document.dart';

/// A runtime-loaded VRM avatar backed by flutter_scene's generic glTF scene.
class VrmAvatar {
  VrmAvatar._({
    required this.root,
    required this.document,
    required Map<int, Node> nodesBySourceIndex,
  }) : _nodesBySourceIndex = nodesBySourceIndex;

  static Future<VrmAvatar> fromBytes(Uint8List bytes) async {
    final document = VrmDocument.fromGlbBytes(bytes);
    final root = await Node.fromGlbBytes(bytes);
    final nodes = mapSourceNodes(document, root);
    final avatar = VrmAvatar._(
      root: root,
      document: document,
      nodesBySourceIndex: nodes,
    );
    avatar._captureHumanoidRestPose();
    return avatar;
  }

  /// Maps glTF source node indices to the engine nodes imported from them.
  ///
  /// flutter_scene builds one [Node] per glTF node and keeps the default
  /// scene's root order and every node's child order, so walking both trees
  /// together recovers the source index of each engine node.
  @visibleForTesting
  static Map<int, Node> mapSourceNodes(VrmDocument document, Node root) {
    final nodes = <int, Node>{};
    void visit(int sourceIndex, Node node) {
      if (nodes.containsKey(sourceIndex)) return;
      nodes[sourceIndex] = node;
      final sourceChildren = sourceIndex < document.nodeChildren.length
          ? document.nodeChildren[sourceIndex]
          : const <int>[];
      final count = math.min(sourceChildren.length, node.children.length);
      for (var i = 0; i < count; i++) {
        visit(sourceChildren[i], node.children[i]);
      }
    }

    final roots = document.sceneRootNodes;
    final rootCount = math.min(roots.length, root.children.length);
    for (var i = 0; i < rootCount; i++) {
      visit(roots[i], root.children[i]);
    }
    return nodes;
  }

  final Node root;
  final VrmDocument document;
  final Map<int, Node> _nodesBySourceIndex;
  final Map<String, double> _expressionWeights = {};
  final Map<String, Quaternion> _humanoidRestRotations = {};

  Map<String, double> get expressionWeights =>
      Map.unmodifiable(_expressionWeights);

  Node? humanBoneNode(String boneName) {
    final sourceIndex = document.humanoidBones[boneName];
    return sourceIndex == null ? null : _nodesBySourceIndex[sourceIndex];
  }

  /// Applies a local-space delta on top of a humanoid bone's authored rest
  /// rotation.
  void setHumanBoneRotation(String boneName, Quaternion delta) {
    final node = humanBoneNode(boneName);
    final rest = _humanoidRestRotations[boneName];
    if (node == null || rest == null) return;
    node.rotation = rest * delta;
  }

  void resetHumanBoneRotation(String boneName) {
    final node = humanBoneNode(boneName);
    final rest = _humanoidRestRotations[boneName];
    if (node != null && rest != null) node.rotation = rest.clone();
  }

  void _captureHumanoidRestPose() {
    for (final boneName in document.humanoidBones.keys) {
      final node = humanBoneNode(boneName);
      if (node != null) _humanoidRestRotations[boneName] = node.rotation;
    }
  }

  /// Sets one VRM expression and reapplies all active morph bindings.
  void setExpression(String name, double weight) {
    setExpressions({name: weight});
  }

  /// Updates several expressions with one morph-buffer application.
  void setExpressions(Map<String, double> weights) {
    for (final entry in weights.entries) {
      final expression = document.expressions[entry.key];
      if (expression == null) throw ArgumentError.value(entry.key, 'name');
      final clamped = entry.value.clamp(0.0, 1.0);
      _expressionWeights[entry.key] = expression.isBinary
          ? (clamped >= 0.5 ? 1.0 : 0.0)
          : clamped;
    }
    _applyExpressions();
  }

  void resetExpressions() {
    _expressionWeights.clear();
    _applyExpressions();
  }

  void _applyExpressions() {
    final nodeWeights = <Node, List<double>>{};

    for (final node in _nodesBySourceIndex.values) {
      final count = node.morphTargetCount;
      if (count > 0) nodeWeights[node] = List<double>.filled(count, 0.0);
    }

    for (final active in _expressionWeights.entries) {
      if (active.value == 0.0) continue;
      final expression = document.expressions[active.key]!;
      for (final bind in expression.morphTargetBinds) {
        final weights = nodeWeights[_nodesBySourceIndex[bind.node]];
        if (weights == null || bind.index >= weights.length) continue;
        weights[bind.index] += bind.weight * active.value;
      }
    }

    for (final entry in nodeWeights.entries) {
      entry.key.setMorphWeights(entry.value);
    }
  }
}
