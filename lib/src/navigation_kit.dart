import 'dart:ui' show Color;

import 'package:flutter/material.dart' show Icons;
import 'package:just_game_engine/just_game_engine.dart';
import 'package:just_game_engine/just_game_engine_3d.dart';

import 'nav_ai.dart';
import 'navigation_components.dart';
import 'navigation_system.dart';
import 'navmesh_render.dart';

/// Navigation on 3-D scenes, on Recast Navigation (`just_recast`): a
/// navmesh baked from the scene's static colliders ([NavMesh3DComponent]),
/// agents that walk it ([NavAgent3DComponent]), obstacles that move
/// ([NavObstacle3DComponent]), links across gaps ([NavLink3DComponent]) and
/// areas of their own cost ([NavArea3DComponent]).
///
/// ```dart
/// final engine = Engine(config: EngineConfig(
///   extensions: [NavigationKit.extension],
///   services: [Graphics3D(), Physics3D()],
/// ));
/// await engine.initialize();
/// NavigationKit.systems(engine).forEach(engine.world.addSystem);
/// ```
///
/// The app builds the native library: `hooks: user_defines: just_recast:
/// build: true` in its pubspec.
abstract final class NavigationKit {
  /// Give it to the engine: the components (saved, loaded, shown in the
  /// editor) and the navmesh's drawing.
  static const ContextExtension extension = _NavigationExtension();

  /// The system, reading mesh colliders' triangles from [engine]'s models.
  static List<System> systems(Engine engine) => [
    NavigationSystem(models: AssetCollider3DGeometry(engine.assets)),
  ];

  /// How they are saved, loaded and shown.
  static List<ComponentDefinition> get definitions => [navMesh, agent, obstacle, link, area];

  /// The field types they are saved through beyond the engine's own: an
  /// obstacle's shape, a link's kind. Registered with the definitions, so
  /// the editor reads and writes them (without them it keeps those
  /// components as raw data, and a bake there has no links or obstacles).
  static List<FieldType> get fieldTypes => const [_obstacleShape, _linkKind];

  static const String _group = 'Navigation';
  static const Color _accent = Color(0xFF1AB3A6);

  static const _obstacleShape = EnumFieldType(
    NavObstacleShape.values,
    fallback: NavObstacleShape.box,
    id: 'navigation.obstacleShape',
  );
  static const _linkKind = EnumFieldType(NavLinkKind.values, fallback: NavLinkKind.jump, id: 'navigation.linkKind');

  static FieldHint _num(String label, String suffix, {double step = 0.05, int digits = 2, String? description}) =>
      FieldHint(label: label, description: description, scrub: ScrubHint(step: step, fractionDigits: digits, suffix: suffix));

  static FieldDefinition _decimal<T extends Component>(String name, double Function(T c) read, void Function(T c, double v) write, {double? min = 0}) =>
      FieldDefinition(name: name, kind: FieldTypes.decimal, read: (c) => read(c as T), write: (c, v) => write(c as T, (v as num).toDouble()), min: min);

  static FieldDefinition _int<T extends Component>(String name, int Function(T c) read, void Function(T c, int v) write, {int? min = 0}) =>
      FieldDefinition(name: name, kind: FieldTypes.integer, read: (c) => read(c as T), write: (c, v) => write(c as T, (v as num).toInt()), min: min?.toDouble());

  static FieldDefinition _bool<T extends Component>(String name, bool Function(T c) read, void Function(T c, bool v) write) =>
      FieldDefinition(name: name, kind: FieldTypes.boolean, read: (c) => read(c as T), write: (c, v) => write(c as T, v as bool));

  static FieldDefinition _text<T extends Component>(String name, String Function(T c) read, void Function(T c, String v) write) =>
      FieldDefinition(name: name, kind: FieldTypes.text, read: (c) => read(c as T), write: (c, v) => write(c as T, v as String));

  static FieldDefinition _vector<T extends Component>(String name, Vector3 Function(T c) read, void Function(T c, Vector3 v) write) =>
      FieldDefinition(name: name, kind: FieldTypes.vector3, read: (c) => read(c as T), write: (c, v) => write(c as T, v as Vector3));

  /// [NavMesh3DComponent].
  static ComponentDefinition<NavMesh3DComponent> get navMesh => ComponentDefinition<NavMesh3DComponent>(
    type: 'NavMesh3DComponent',
    id: 'nav_mesh_3d_5e1c7a20',
    create: NavMesh3DComponent.new,
    hints: ComponentHints(
      dimensions: Dimensions.threeD,
      name: 'NavMesh',
      group: _group,
      description:
          "The scene's navmesh: where its agents can walk, baked from its static colliders (with its "
          'Nav Areas and Nav Links) or read from its baked file. One a scene, at the origin.',
      icon: Icons.route,
      accentColor: _accent,
      fields: {
        'navmeshPath': const FieldHint(label: 'Baked file', fileExtensions: ['navmesh']),
        'bakeOnLoad': const FieldHint(label: 'Bake on load', description: 'When there is no baked file.'),
        'agentRadius': _num('Agent radius', 'm'),
        'agentHeight': _num('Agent height', 'm'),
        'agentMaxClimb': _num('Step height', 'm'),
        'agentMaxSlope': _num('Max slope', '°', step: 1, digits: 0),
        'cellSize': _num('Cell size', 'm', step: 0.01),
        'cellHeight': _num('Cell height', 'm', step: 0.01),
        'tileSize': const FieldHint(label: 'Tile size', description: 'Cells per tile side.'),
        'maxAgents': const FieldHint(label: 'Max agents'),
        'maxObstacles': const FieldHint(label: 'Max obstacles'),
        'findCover': const FieldHint(label: 'Find cover', description: 'Cover points along its walls, for agents taking cover.'),
        'showNavMesh': const FieldHint(label: 'Show navmesh'),
        'showCoverPoints': const FieldHint(label: 'Show cover', description: 'Low cover amber, high cover coral.'),
      },
    ),
    fields: [
      _text<NavMesh3DComponent>('navmeshPath', (c) => c.navmeshPath, (c, v) => c.navmeshPath = v),
      _bool<NavMesh3DComponent>('bakeOnLoad', (c) => c.bakeOnLoad, (c, v) => c.bakeOnLoad = v),
      _decimal<NavMesh3DComponent>('agentRadius', (c) => c.agentRadius, (c, v) => c.agentRadius = v),
      _decimal<NavMesh3DComponent>('agentHeight', (c) => c.agentHeight, (c, v) => c.agentHeight = v),
      _decimal<NavMesh3DComponent>('agentMaxClimb', (c) => c.agentMaxClimb, (c, v) => c.agentMaxClimb = v),
      _decimal<NavMesh3DComponent>('agentMaxSlope', (c) => c.agentMaxSlope, (c, v) => c.agentMaxSlope = v),
      _decimal<NavMesh3DComponent>('cellSize', (c) => c.cellSize, (c, v) => c.cellSize = v),
      _decimal<NavMesh3DComponent>('cellHeight', (c) => c.cellHeight, (c, v) => c.cellHeight = v),
      _int<NavMesh3DComponent>('tileSize', (c) => c.tileSize, (c, v) => c.tileSize = v),
      _int<NavMesh3DComponent>('maxAgents', (c) => c.maxAgents, (c, v) => c.maxAgents = v),
      _int<NavMesh3DComponent>('maxObstacles', (c) => c.maxObstacles, (c, v) => c.maxObstacles = v),
      _bool<NavMesh3DComponent>('findCover', (c) => c.findCover, (c, v) => c.findCover = v),
      _bool<NavMesh3DComponent>('showNavMesh', (c) => c.showNavMesh, (c, v) => c.showNavMesh = v),
      _bool<NavMesh3DComponent>('showCoverPoints', (c) => c.showCoverPoints, (c, v) => c.showCoverPoints = v),
    ],
  );

  /// [NavAgent3DComponent].
  static ComponentDefinition<NavAgent3DComponent> get agent => ComponentDefinition<NavAgent3DComponent>(
    type: 'NavAgent3DComponent',
    id: 'nav_agent_3d_8b42d91e',
    create: NavAgent3DComponent.new,
    hints: ComponentHints(
      dimensions: Dimensions.threeD,
      name: 'Nav Agent',
      group: _group,
      description:
          'Walks the navmesh to wherever it is sent, round walls, obstacles and other agents. '
          'With a Character Body 3D its body walks; without one its transform moves.',
      icon: Icons.directions_walk,
      accentColor: _accent,
      fields: {
        'speed': _num('Speed', 'm/s'),
        'acceleration': _num('Acceleration', 'm/s²', step: 0.5, digits: 1),
        'radius': _num('Radius', 'm'),
        'height': _num('Height', 'm'),
        'separation': _num('Separation', '', step: 0.1, digits: 1),
        'avoidance': const FieldHint(label: 'Avoidance', description: 'Quality 0-3.'),
        'stoppingDistance': _num('Stops within', 'm'),
        'drive': const FieldHint(label: 'Moves it'),
        'faceMovement': const FieldHint(label: 'Faces its way'),
        'turnSpeed': _num('Turn speed', 'rad/s', step: 0.5, digits: 1),
        'facingOffset': _num('Facing offset', 'rad', step: 0.1),
      },
    ),
    fields: [
      _decimal<NavAgent3DComponent>('speed', (c) => c.speed, (c, v) => c.speed = v),
      _decimal<NavAgent3DComponent>('acceleration', (c) => c.acceleration, (c, v) => c.acceleration = v),
      _decimal<NavAgent3DComponent>('radius', (c) => c.radius, (c, v) => c.radius = v),
      _decimal<NavAgent3DComponent>('height', (c) => c.height, (c, v) => c.height = v),
      _decimal<NavAgent3DComponent>('separation', (c) => c.separation, (c, v) => c.separation = v),
      _int<NavAgent3DComponent>('avoidance', (c) => c.avoidance, (c, v) => c.avoidance = v.clamp(0, 3)),
      _decimal<NavAgent3DComponent>('stoppingDistance', (c) => c.stoppingDistance, (c, v) => c.stoppingDistance = v),
      _bool<NavAgent3DComponent>('drive', (c) => c.drive, (c, v) => c.drive = v),
      _bool<NavAgent3DComponent>('faceMovement', (c) => c.faceMovement, (c, v) => c.faceMovement = v),
      _decimal<NavAgent3DComponent>('turnSpeed', (c) => c.turnSpeed, (c, v) => c.turnSpeed = v),
      _decimal<NavAgent3DComponent>('facingOffset', (c) => c.facingOffset, (c, v) => c.facingOffset = v, min: null),
    ],
  );

  /// [NavObstacle3DComponent].
  static ComponentDefinition<NavObstacle3DComponent> get obstacle => ComponentDefinition<NavObstacle3DComponent>(
    type: 'NavObstacle3DComponent',
    id: 'nav_obstacle_3d_3f9a6c55',
    create: NavObstacle3DComponent.new,
    hints: ComponentHints(
      dimensions: Dimensions.threeD,
      name: 'Nav Obstacle',
      group: _group,
      description:
          'Cuts the navmesh where it stands and again when it moves or turns: crates, barrels, doors. '
          'Not baked in.',
      icon: Icons.block,
      accentColor: _accent,
      fields: {
        'shape': const FieldHint(label: 'Shape'),
        'size': const FieldHint(label: 'Size', description: "A cylinder's: x across, y tall."),
        'moveThreshold': _num('Recut after', 'm'),
      },
    ),
    fields: [
      FieldDefinition(
        name: 'shape',
        kind: _obstacleShape,
        read: (c) => (c as NavObstacle3DComponent).shape,
        write: (c, v) => (c as NavObstacle3DComponent).shape = v as NavObstacleShape,
      ),
      _vector<NavObstacle3DComponent>('size', (c) => c.size, (c, v) => c.size = v),
      _decimal<NavObstacle3DComponent>('moveThreshold', (c) => c.moveThreshold, (c, v) => c.moveThreshold = v),
    ],
  );

  /// [NavLink3DComponent].
  static ComponentDefinition<NavLink3DComponent> get link => ComponentDefinition<NavLink3DComponent>(
    type: 'NavLink3DComponent',
    id: 'nav_link_3d_c7d0e214',
    create: NavLink3DComponent.new,
    hints: ComponentHints(
      dimensions: Dimensions.threeD,
      name: 'Nav Link',
      group: _group,
      description:
          'A way across the navmesh does not have, from here to its End (or Offset): a jump, a drop, a '
          'vault over low cover, a ladder. Baked in.',
      icon: Icons.call_split,
      accentColor: _accent,
      fields: {
        'kind': const FieldHint(label: 'Kind'),
        'end': const FieldHint(label: 'End', description: 'The entity it leads to; empty: Offset.'),
        'offset': const FieldHint(label: 'Offset'),
        'bidirectional': const FieldHint(label: 'Both ways'),
        'radius': _num('Radius', 'm'),
        'cost': _num('Cost', '×', step: 0.1, digits: 1),
      },
    ),
    fields: [
      FieldDefinition(
        name: 'kind',
        kind: _linkKind,
        read: (c) => (c as NavLink3DComponent).kind,
        write: (c, v) => (c as NavLink3DComponent).kind = v as NavLinkKind,
      ),
      _text<NavLink3DComponent>('end', (c) => c.end, (c, v) => c.end = v),
      _vector<NavLink3DComponent>('offset', (c) => c.offset, (c, v) => c.offset = v),
      _bool<NavLink3DComponent>('bidirectional', (c) => c.bidirectional, (c, v) => c.bidirectional = v),
      _decimal<NavLink3DComponent>('radius', (c) => c.radius, (c, v) => c.radius = v),
      _decimal<NavLink3DComponent>('cost', (c) => c.cost, (c, v) => c.cost = v),
    ],
  );

  /// [NavArea3DComponent].
  static ComponentDefinition<NavArea3DComponent> get area => ComponentDefinition<NavArea3DComponent>(
    type: 'NavArea3DComponent',
    id: 'nav_area_3d_91b5f3c8',
    create: NavArea3DComponent.new,
    hints: ComponentHints(
      dimensions: Dimensions.threeD,
      name: 'Nav Area',
      group: _group,
      description: 'A box of the navmesh with its own cost (paths prefer cheap ground), or area 0 to cut it out. Baked in.',
      icon: Icons.texture,
      accentColor: _accent,
      fields: {
        'area': const FieldHint(label: 'Area', description: '0 cuts it out; 2-9 or 14-62 your own.'),
        'size': const FieldHint(label: 'Size'),
        'cost': _num('Cost', '×', step: 0.1, digits: 1),
      },
    ),
    fields: [
      _int<NavArea3DComponent>('area', (c) => c.area, (c, v) => c.area = v.clamp(0, 62)),
      _vector<NavArea3DComponent>('size', (c) => c.size, (c, v) => c.size = v),
      _decimal<NavArea3DComponent>('cost', (c) => c.cost, (c, v) => c.cost = v),
    ],
  );
}

final class _NavigationExtension implements RefreshableExtension {
  const _NavigationExtension();

  @override
  String get id => 'just_navigation_kit';

  @override
  void install(EngineContext context) {
    context.fieldTypes.registerAll(NavigationKit.fieldTypes, ifAbsent: true);
    context.definitions.registerAll(NavigationKit.definitions, ifAbsent: true);
    context.renderProviders.register(NavMeshRenderProvider());
    registerNavigationNodes(context.ai.nodes);
  }

  @override
  void refresh(EngineContext context) {
    context.fieldTypes.registerAll(NavigationKit.fieldTypes, override: true);
    context.definitions.refresh(NavigationKit.definitions);
    registerNavigationNodes(context.ai.nodes);
  }
}
