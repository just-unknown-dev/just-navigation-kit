import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:just_editor_core/just_editor_core.dart';
import 'package:just_game_engine/just_game_engine.dart';

import '../navigation_components.dart';
import '../navigation_system.dart';

/// The navigation kit in the editor:
///
/// - palette pieces every 3-D Level Designer offers: the scene's NavMesh,
///   links (a jump, a drop, a vault), areas (no-go, costly) and an
///   obstacle;
/// - in a NavMesh's inspector card: Bake (its header button, and one under
///   its fields: from the scene's static colliders, in another isolate; the
///   navmesh file written into the project), and what is loaded and baked;
/// - icons in the scene tree, and markers for links, areas and obstacles,
///   which draw nothing of their own.
///
/// Design-time only: import `package:just_navigation_kit/editor.dart` from
/// the game's debug entry point.
class NavigationModule extends EditorModule {
  @override
  String get id => 'just_navigation_kit';

  @override
  String get name => 'Navigation';

  @override
  IconData? get icon => Icons.route;

  static const Color _color = Color(0xFF1AB3A6);
  static const String _category = 'Navigation';

  @override
  List<PrefabDefinition> get sharedPrefabs => [
    _prefab('nav_mesh', 'NavMesh', Icons.route, "The scene's navmesh: one a scene, at the origin.", (at) => [
      TransformComponent(),
      NavMesh3DComponent(showNavMesh: true),
    ]),
    _prefab('nav_link_jump', 'Nav Link (jump)', Icons.call_split, 'A jump 2 m ahead, both ways: move its end.', (at) => [
      TransformComponent(position: at.position + at.normal * 0.1),
      NavLink3DComponent(kind: NavLinkKind.jump, offset: Vector3(0, 0, 2)),
    ]),
    _prefab('nav_link_drop', 'Nav Link (drop)', Icons.south, 'A drop down off a ledge: one way.', (at) => [
      TransformComponent(position: at.position + at.normal * 0.1),
      NavLink3DComponent(kind: NavLinkKind.drop, offset: Vector3(0, 2, 1.5), bidirectional: false),
    ]),
    _prefab('nav_link_vault', 'Nav Link (vault)', Icons.swap_vert, 'Over low cover, both ways.', (at) => [
      TransformComponent(position: at.position + at.normal * 0.1),
      NavLink3DComponent(kind: NavLinkKind.vault, offset: Vector3(0, 0, 1.6), cost: 1.5),
    ]),
    _prefab('nav_area_nogo', 'Nav Area (no-go)', Icons.do_not_step, 'Cuts the navmesh: nobody walks here.', (at) => [
      TransformComponent(position: at.position + at.normal * 1.5),
      NavArea3DComponent(area: 0),
    ]),
    _prefab('nav_area_costly', 'Nav Area (costly)', Icons.texture, 'Walked only when no cheaper way is near.', (at) => [
      TransformComponent(position: at.position + at.normal * 1.5),
      NavArea3DComponent(area: 2, cost: 4),
    ]),
    _prefab('nav_obstacle', 'Nav Obstacle', Icons.block, 'Cuts the navmesh where it stands, again when it moves.', (at) => [
      TransformComponent(position: at.position + at.normal * 0.5),
      NavObstacle3DComponent(),
    ]),
  ];

  @override
  List<PrefabCategory> get prefabCategories => const [];

  static PrefabDefinition _prefab(
    String id,
    String name,
    IconData icon,
    String description,
    List<Component> Function(SurfacePoint at) buildAt,
  ) => PrefabDefinition(
    id: id,
    name: name,
    category: _category,
    icon: icon,
    color: _color,
    description: description,
    placement: PrefabPlacement.point,
    dimensions: Dimensions.threeD,
    namePrefix: name.replaceAll(RegExp(r'[^A-Za-z]'), ''),
    buildAt: buildAt,
    build: (position, size) => buildAt(SurfacePoint(Vector3(position.dx, 0, position.dy), Vector3(0, -1, 0))),
  );

  @override
  List<ComponentEditorExtras> get componentExtras => [
    ComponentEditorExtras(
      type: 'NavMesh3DComponent',
      summary: (c) => NavMeshBaker.summaryOf(c as NavMesh3DComponent),
      actions: [
        InspectorAction(
          id: 'navigation.bake',
          label: 'Bake the navmesh',
          icon: Icons.layers_outlined,
          run: (context, c) async {
            final scope = EditorScopeProvider.maybeOf(context);
            if (scope != null) await NavMeshBaker.bake(scope, c as NavMesh3DComponent);
          },
        ),
      ],
      section: (context, c) => _NavMeshPanel(mesh: c as NavMesh3DComponent),
    ),
  ];

  @override
  List<EntityIcon> get entityIcons => [
    EntityIcon(
      id: 'navigation',
      order: 45,
      of: (e) {
        if (e.hasComponent<NavMesh3DComponent>()) return Icons.route;
        if (e.hasComponent<NavLink3DComponent>()) return Icons.call_split;
        if (e.hasComponent<NavArea3DComponent>()) return Icons.texture;
        if (e.hasComponent<NavObstacle3DComponent>()) return Icons.block;
        if (e.hasComponent<NavAgent3DComponent>()) return Icons.directions_walk;
        return null;
      },
    ),
  ];

  @override
  List<EditorMarker> get markers => const [
    EditorMarker(id: 'navLink', components: [NavLink3DComponent], icon: Icons.call_split, color: _color),
    EditorMarker(id: 'navArea', components: [NavArea3DComponent], icon: Icons.texture, color: Color(0xFFF5746F)),
  ];
}

/// Bakes a scene's navmesh from the editor, and keeps what came of it for
/// the NavMesh's card: its header button and its panel share it.
abstract final class NavMeshBaker {
  static final Expando<_BakeState> _states = Expando('navmeshBake');

  static _BakeState _of(NavMesh3DComponent m) => _states[m] ??= _BakeState();

  /// A few words for the card's header.
  static String summaryOf(NavMesh3DComponent m) {
    if (_of(m).baking.value) return 'baking…';
    return switch (m.status) {
      NavMeshStatus.idle => m.navmeshPath.isEmpty ? 'not baked' : 'not loaded',
      NavMeshStatus.loading => 'loading',
      NavMeshStatus.baking => 'baking…',
      NavMeshStatus.ready => m.lastBake == null ? 'ready' : 'baked',
      NavMeshStatus.failed => 'failed',
    };
  }

  /// Bakes [mesh]'s navmesh through the scene's [NavigationSystem] and writes
  /// it to the project ([NavMesh3DComponent.navmeshPath], named after the
  /// entity when empty); the scene is marked unsaved.
  static Future<void> bake(EditorScope scope, NavMesh3DComponent mesh) async {
    final state = _of(mesh);
    if (state.baking.value) return;
    final system = scope.world.getSystem<NavigationSystem>();
    if (system == null) {
      state.result.value = const _BakeResult.failed(
        'The game adds no NavigationSystem: add NavigationKit.systems(engine) to its systems.',
      );
      return;
    }
    state.baking.value = true;
    try {
      final bake = await system.bake();
      if (mesh.navmeshPath.isEmpty) {
        final owner = _ownerOf(scope, mesh);
        final name = (owner?.name ?? 'navmesh').toLowerCase().replaceAll(RegExp(r'[^a-z0-9_]+'), '_');
        mesh.navmeshPath = 'assets/navmesh/$name.navmesh';
      }
      final file = File('${scope.projectRoot}/${mesh.navmeshPath}');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bake.data, flush: true);
      mesh.debugRevision = -1;
      scope.sceneState.markDirty();
      state.result.value = _BakeResult.done(
        'Baked in ${bake.milliseconds.toStringAsFixed(0)} ms · ${bake.tilesX} × ${bake.tilesZ} tiles · '
        '${(bake.data.length / 1024).toStringAsFixed(1)} KiB',
        mesh.navmeshPath,
      );
    } on Object catch (error) {
      state.result.value = _BakeResult.failed('The bake failed: $error');
    } finally {
      state.baking.value = false;
    }
  }

  static Entity? _ownerOf(EditorScope scope, Component component) {
    for (final e in scope.world.query([NavMesh3DComponent])) {
      if (identical(e.getComponent<NavMesh3DComponent>(), component)) return e;
    }
    return null;
  }
}

final class _BakeState {
  final ValueNotifier<bool> baking = ValueNotifier(false);
  final ValueNotifier<_BakeResult?> result = ValueNotifier(null);
}

final class _BakeResult {
  const _BakeResult.done(this.text, this.path) : failed = false;
  const _BakeResult.failed(this.text) : path = '', failed = true;

  final String text;
  final String path;
  final bool failed;
}

/// Under a NavMesh's fields: Bake, what is loaded now (tiles, polygons,
/// links, obstacles, agents, cover) and what the last bake made. Read again
/// twice a second, as the game changes it.
class _NavMeshPanel extends StatefulWidget {
  const _NavMeshPanel({required this.mesh});

  final NavMesh3DComponent mesh;

  @override
  State<_NavMeshPanel> createState() => _NavMeshPanelState();
}

class _NavMeshPanelState extends State<_NavMeshPanel> {
  Timer? _tick;
  String _shown = '';

  _BakeState get _state => NavMeshBaker._of(widget.mesh);

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (!mounted) return;
      final now = _loaded(EditorScopeProvider.maybeOf(context));
      if (now != _shown) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  /// What is loaded now, in a line or two.
  String _loaded(EditorScope? scope) {
    final m = widget.mesh;
    final system = scope?.world.getSystem<NavigationSystem>();
    final nav = system?.navWorld;
    if (system == null) return 'No NavigationSystem in this game.';
    if (nav == null) {
      return switch (m.status) {
        NavMeshStatus.idle => m.navmeshPath.isEmpty
            ? 'Not baked yet.'
            : 'Loads ${m.navmeshPath} when the scene runs.',
        NavMeshStatus.loading => 'Loading ${m.navmeshPath}…',
        NavMeshStatus.baking => 'Baking…',
        NavMeshStatus.ready => 'Ready.',
        NavMeshStatus.failed => 'It failed: ${m.message}',
      };
    }
    final s = nav.stats;
    final cover = system.coverPoints;
    final low = cover.where((c) => c.low).length;
    return '${s.tiles} tiles · ${s.polygons} polygons · ${s.links} links\n'
        '${s.obstacles} obstacles · ${s.agents} agents · '
        '${cover.isEmpty ? 'cover found once it plays' : '${cover.length} cover points ($low low)'}';
  }

  @override
  Widget build(BuildContext context) {
    final scope = EditorScopeProvider.maybeOf(context);
    _shown = _loaded(scope);
    final body = TextStyle(color: EditorTheme.textSecondary, fontSize: 10.5, height: 1.45);
    return Padding(
      padding: EdgeInsets.only(top: EditorMetrics.gapMd, bottom: EditorMetrics.gapSm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ValueListenableBuilder<bool>(
            valueListenable: _state.baking,
            builder: (context, baking, _) => Row(
              children: [
                EditorButton(
                  label: baking ? 'Baking…' : 'Bake navmesh',
                  icon: Icons.layers_outlined,
                  kind: EditorButtonKind.primary,
                  onPressed: baking || scope == null ? null : () => NavMeshBaker.bake(scope, widget.mesh),
                ),
                SizedBox(width: EditorMetrics.gapLg),
                if (baking)
                  SizedBox.square(
                    dimension: 12,
                    child: CircularProgressIndicator(strokeWidth: 1.6, color: EditorTheme.primaryBright),
                  ),
              ],
            ),
          ),
          SizedBox(height: EditorMetrics.gapMd),
          Text(_shown, style: body),
          ValueListenableBuilder<_BakeResult?>(
            valueListenable: _state.result,
            builder: (context, result, _) {
              if (result == null) return const SizedBox.shrink();
              return Padding(
                padding: EdgeInsets.only(top: EditorMetrics.gapSm),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      result.failed ? Icons.error_outline_rounded : Icons.check_circle_outline_rounded,
                      size: EditorMetrics.iconSm,
                      color: result.failed ? EditorTheme.error : EditorTheme.success,
                    ),
                    SizedBox(width: EditorMetrics.gapSm),
                    Expanded(
                      child: Text(
                        result.failed ? result.text : '${result.text}\n→ ${result.path}',
                        style: body.copyWith(color: result.failed ? EditorTheme.error : EditorTheme.textSecondary),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
          Padding(
            padding: EdgeInsets.only(top: EditorMetrics.gapSm),
            child: Text(
              'Bake again after changing the level\'s static colliders, links or areas; '
              'the game reads the file (list its folder in pubspec.yaml).',
              style: TextStyle(color: EditorTheme.textMuted, fontSize: 10, height: 1.4),
            ),
          ),
        ],
      ),
    );
  }
}
