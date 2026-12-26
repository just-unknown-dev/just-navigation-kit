import 'dart:async';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart' show rootBundle;
import 'package:just_game_engine/just_game_engine.dart';
import 'package:just_game_engine/just_game_engine_3d.dart';
import 'package:just_recast/just_recast.dart';

import 'cover_points.dart';
import 'nav_ai.dart';
import 'nav_covers.dart';
import 'navigation_components.dart';
import 'navmesh_geometry.dart';

/// Reads a baked navmesh file; null when there is none.
typedef NavMeshReader = Future<Uint8List?> Function(String path);

/// Runs a scene's navigation, once a step before physics:
///
/// - the scene's [NavMesh3DComponent]: its navmesh read from its file, or
///   baked from the scene's static colliders in another isolate (the frame
///   never waits), then loaded;
/// - [NavObstacle3DComponent]s: carved in when they appear, again when they
///   move or turn, out when they go (a few tiles a step);
/// - [NavAgent3DComponent]s: in Detour's crowd while active; each step an
///   agent with a body is put where its body is, the crowd steps, and its
///   body gets the crowd's velocity (or is carried across a link).
///
/// [world]'s queries (paths, raycasts, nearest points, walls) are there for
/// anything else once it is ready ([navWorld]).
class NavigationSystem extends System implements OriginShiftListener {
  NavigationSystem({NavMeshReader? read, this.models}) : _read = read ?? _readAsset;

  /// Where mesh colliders' triangles come from when it bakes.
  final Collider3DGeometry? models;

  final NavMeshReader _read;

  @override
  int get priority => SystemPriorities.playerControl - 4;

  @override
  List<Type> get requiredComponents => const [NavMesh3DComponent];

  NavWorld? _nav;
  Entity? _owner;
  bool _starting = false;
  int _generation = 0;
  double _waited = 0;

  /// The loaded navmesh; null until it is ready.
  NavWorld? get navWorld => _nav;

  /// The scene's navmesh component, once one is found.
  NavMesh3DComponent? get navMesh => _owner?.getComponent<NavMesh3DComponent>();

  /// Seconds the last step's navigation took (for a profiler).
  double lastStepSeconds = 0;

  /// Cover along the navmesh's walls (found once physics has the scene's
  /// bodies, again when the navmesh changes): for agents to hide at.
  List<NavCoverPoint> get coverPoints => _cover;
  List<NavCoverPoint> _cover = const [];

  /// Which agent hides where: picks cover and keeps it for one.
  late final NavCovers covers = NavCovers(this);

  @override
  void onAddedToWorld() {
    world.floatingOrigin.addListener(this);
    NavMover.of(world.context).attach(world, this);
  }

  @override
  void onRemovedFromWorld() {
    world.floatingOrigin.removeListener(this);
    NavMover.of(world.context).attach(world, null);
  }

  /// The world moved back by [by]: the navmesh and its agents stay where
  /// they truly are (Recast's space is true coordinates); what was worked
  /// out in the world's — cover points, the navmesh's drawing — is worked
  /// out again.
  @override
  void onOriginShift(Vector3 by) {
    _coverRevision = -1;
    _sinceCover = double.infinity;
    covers.shiftOrigin(by);
    final m = _owner?.getComponent<NavMesh3DComponent>();
    if (m != null) m.debugRevision = -1;
  }
  int _coverRevision = -1;
  double _sinceCover = 0;
  Physics3DQueries? _rays;
  Physics3DSystem? _raysOf;

  final Stopwatch _clock = Stopwatch();
  final Quaternion _q = Quaternion.identity();
  final Vector3 _forward = Vector3.zero();

  // What is in the crowd and carved into the navmesh, to take out what
  // went away with its entity (destroyed, or the component removed).
  final Set<NavAgent3DComponent> _inCrowd = {};
  final Set<NavObstacle3DComponent> _carved = {};
  int _step = 0;

  static Future<Uint8List?> _readAsset(String path) async {
    try {
      final data = await rootBundle.load(path);
      return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    } on Object {
      return null;
    }
  }

  /// How [m] bakes.
  static NavMeshConfig configOf(NavMesh3DComponent m) => NavMeshConfig(
    cellSize: m.cellSize,
    cellHeight: m.cellHeight,
    agentHeight: m.agentHeight,
    agentRadius: m.agentRadius,
    agentMaxClimb: m.agentMaxClimb,
    agentMaxSlope: m.agentMaxSlope,
    tileSize: m.tileSize,
    maxObstacles: m.maxObstacles,
  );

  /// Bakes the scene's navmesh now (from its static colliders, areas and
  /// links), in another isolate, and loads it. The editor's Bake calls this;
  /// a game whose level changed can too. Returns the bake (save its data to
  /// the component's [NavMesh3DComponent.navmeshPath] to skip baking next
  /// time).
  Future<NavMeshBake> bake() async {
    final owner = _owner ?? _findOwner();
    final m = owner?.getComponent<NavMesh3DComponent>();
    if (m == null) throw StateError('the scene has no NavMesh3DComponent.');
    final gen = ++_generation;
    m
      ..status = NavMeshStatus.baking
      ..message = '';
    try {
      final gathered = NavMeshGeometry(models: models).gather(world);
      final config = configOf(m);
      final input = gathered.input;
      final result = await Isolate.run(() => input.bake(config));
      if (gen == _generation) {
        _load(owner!, m, result.data);
        m.lastBake = result;
      }
      return result;
    } on Object catch (error) {
      if (gen == _generation) {
        m
          ..status = NavMeshStatus.failed
          ..message = '$error';
      }
      rethrow;
    }
  }

  Entity? _findOwner() {
    for (final e in entities) {
      if (e.isActive) return e;
    }
    return null;
  }

  void _load(Entity owner, NavMesh3DComponent m, Uint8List data) {
    _dropWorld();
    final nav = NavWorld.load(data, maxAgents: m.maxAgents, maxAgentRadius: math.max(m.agentRadius * 2, 0.6));
    _nav = nav;
    _owner = owner;
    for (final kind in NavLinkKind.values) {
      final cost = _linkCost(kind);
      if (cost != null) nav.setAreaCost(NavAreas.ofLink(kind), cost);
    }
    for (final e in world.query([NavArea3DComponent])) {
      final a = e.getComponent<NavArea3DComponent>()!;
      if (a.area > 0) nav.setAreaCost(a.area, a.cost);
    }
    m
      ..status = NavMeshStatus.ready
      ..message = ''
      ..revision += 1;
  }

  double? _linkCost(NavLinkKind kind) {
    for (final e in world.query([NavLink3DComponent])) {
      final l = e.getComponent<NavLink3DComponent>()!;
      if (l.kind == kind) return l.cost;
    }
    return null;
  }

  void _dropWorld() {
    // agents and obstacles go with the world: they join the next one
    for (final e in world.query([NavAgent3DComponent])) {
      final a = e.getComponent<NavAgent3DComponent>()!
        ..index = -1
        ..appliedVersion = -1
        ..appliedSpeed = null;
      a.hasPath = false;
    }
    for (final e in world.query([NavObstacle3DComponent])) {
      e.getComponent<NavObstacle3DComponent>()!.handle = 0;
    }
    for (final a in _inCrowd) {
      a.index = -1;
    }
    for (final o in _carved) {
      o.handle = 0;
    }
    _inCrowd.clear();
    _carved.clear();
    // cover belongs to the navmesh it was found on
    _cover = const [];
    _coverRevision = -1;
    _nav?.dispose();
    _nav = null;
  }

  Future<void> _start(Entity owner, NavMesh3DComponent m) async {
    _starting = true;
    _owner = owner;
    final gen = _generation;
    try {
      if (!Recast.isAvailable) {
        m
          ..status = NavMeshStatus.failed
          ..message = Recast.check() ?? '';
        debugPrint('NavigationSystem: ${m.message}');
        return;
      }
      Uint8List? data;
      if (m.navmeshPath.isNotEmpty) {
        m.status = NavMeshStatus.loading;
        data = await _read(m.navmeshPath);
      }
      if (gen != _generation) return;
      if (data != null) {
        try {
          _load(owner, m, data);
          return;
        } on Object catch (error) {
          debugPrint('NavigationSystem: ${m.navmeshPath} does not load ($error); baking instead.');
        }
      }
      if (!m.bakeOnLoad) {
        m
          ..status = NavMeshStatus.failed
          ..message = m.navmeshPath.isEmpty ? 'no navmesh file, and baking on load is off' : '${m.navmeshPath} is not there';
        return;
      }
      await bake();
    } on Object catch (error) {
      debugPrint('NavigationSystem: the navmesh failed: $error');
    } finally {
      _starting = false;
    }
  }

  /// Each step it runs the navmesh; paused (a step of no time, as the
  /// editor's while a scene is authored) it still loads it and hands what
  /// is drawn over, so the navmesh shows in the editor too.
  @override
  void update(double deltaTime) {
    final owner = _findOwner();
    if (owner == null) {
      if (_nav != null) {
        _generation++;
        _dropWorld();
        _owner = null;
      }
      return;
    }
    if (!identical(owner, _owner) && _nav != null) {
      _generation++;
      _dropWorld();
    }
    final m = owner.getComponent<NavMesh3DComponent>()!;
    final nav = _nav;
    if (nav == null) {
      if (!_starting && m.status != NavMeshStatus.failed && m.status != NavMeshStatus.baking) {
        // a bake waits a moment for mesh colliders' models to load
        final gathered = m.navmeshPath.isEmpty ? NavMeshGeometry(models: models).gather(world) : null;
        if (gathered != null && gathered.waiting > 0 && _waited < 5) {
          _waited += deltaTime;
          return;
        }
        unawaited(_start(owner, m));
      }
      return;
    }
    _clock
      ..reset()
      ..start();
    if (deltaTime > 0) {
      _step++;
      _obstacles(nav);
      _agentsBefore(nav);
      if (nav.update(deltaTime)) m.revision += 1;
      _agentsAfter(nav, deltaTime);
      _findCover(nav, m, deltaTime);
    }
    if (m.showNavMesh && m.debugRevision != m.revision) {
      final (tris, areas) = nav.debugTriangles();
      m
        ..debugTriangles = tris
        ..debugOrigin.setFrom(world.floatingOrigin.offset)
        ..debugAreas = areas
        ..debugRevision = m.revision;
    }
    _clock.stop();
    lastStepSeconds = _clock.elapsedMicroseconds / 1e6;
  }

  // ── cover ──

  void _findCover(NavWorld nav, NavMesh3DComponent m, double dt) {
    if (!m.findCover) {
      _coverRevision = -1; // found afresh when it is turned back on
      if (_cover.isNotEmpty) {
        _cover = const [];
        covers.onFound(_cover);
        m
          ..debugCover = Float32List(0)
          ..coverRevision += 1;
      }
      return;
    }
    _sinceCover += dt;
    covers.dropGone();
    // after physics has stepped with the scene's bodies, and not more often
    // than every two seconds while obstacles keep changing the navmesh
    if (m.revision == _coverRevision || _sinceCover < (_coverRevision < 0 ? 0.3 : 2)) return;
    final physics = world.getSystem<Physics3DSystem>();
    if (physics == null || !physics.hasWorld) return;
    if (!identical(physics, _raysOf)) {
      _raysOf = physics;
      _rays = Physics3DQueries(physics);
    }
    _cover = NavCover.find(nav, _rays!, worldOrigin: world.floatingOrigin.offset);
    covers.onFound(_cover);
    _coverRevision = m.revision;
    _sinceCover = 0;
    final d = Float32List(_cover.length * 4);
    for (var i = 0; i < _cover.length; i++) {
      final c = _cover[i];
      d
        ..[i * 4] = c.position.x
        ..[i * 4 + 1] = c.position.y
        ..[i * 4 + 2] = c.position.z
        ..[i * 4 + 3] = c.low ? 1 : 0;
    }
    m
      ..debugCover = d
      ..coverRevision += 1;
  }

  // ── obstacles ──

  void _obstacles(NavWorld nav) {
    for (final e in world.query([NavObstacle3DComponent, TransformComponent])) {
      final o = e.getComponent<NavObstacle3DComponent>()!..seenStep = _step;
      if (!e.isActive) {
        if (o.handle != 0) {
          nav.removeObstacle(o.handle);
          o.handle = 0;
          _carved.remove(o);
        }
        continue;
      }
      final t = e.getComponent<TransformComponent>()!;
      t.rotationInto(_q);
      final f = _forward..setValues(0, 0, 1);
      _q.rotate(f);
      final yaw = math.atan2(f.x, f.z);
      if (o.handle != 0) {
        final moved = o.placedAt.distanceTo(t.position) > o.moveThreshold;
        final turned = ((yaw - o.placedYaw + math.pi) % (2 * math.pi) - math.pi).abs() > 0.2;
        if (!moved && !turned) continue;
        nav.removeObstacle(o.handle);
        o.handle = 0;
      }
      final s = t.scale;
      final (x, y, z) = NavSpace.toRecast(t.position.x, t.position.y, t.position.z, world.floatingOrigin.offset);
      final hx = o.size.x / 2 * s.x.abs(), hy = o.size.y / 2 * s.y.abs(), hz = o.size.z / 2 * s.z.abs();
      o.handle = switch (o.shape) {
        // Recast's yaw turns the other way round (its z is the engine's -z)
        NavObstacleShape.box => nav.addBoxObstacle(x, y, z, hx, hy, hz, -yaw),
        // a cylinder stands on its foot
        NavObstacleShape.cylinder => nav.addCylinderObstacle(x, y - hy, z, math.max(hx, hz), hy * 2),
      };
      o.placedAt.setFrom(t.position);
      o.placedYaw = yaw;
      if (o.handle != 0) _carved.add(o);
    }
    // gone with their entities
    _carved.removeWhere((o) {
      if (o.seenStep == _step) return false;
      if (o.handle != 0) nav.removeObstacle(o.handle);
      o.handle = 0;
      return true;
    });
  }

  // ── agents ──

  void _agentsBefore(NavWorld nav) {
    for (final e in world.query([NavAgent3DComponent, TransformComponent])) {
      final a = e.getComponent<NavAgent3DComponent>()!..seenStep = _step;
      if (!e.isActive) {
        if (a.index >= 0) {
          nav.removeAgent(a.index);
          a.index = -1;
          _inCrowd.remove(a);
        }
        continue;
      }
      final t = e.getComponent<TransformComponent>()!;
      final (x, y, z) = NavSpace.toRecast(t.position.x, t.position.y, t.position.z, world.floatingOrigin.offset);
      if (a.index < 0) {
        a.index = nav.addAgent(x, y, z,
            radius: a.radius, height: a.height, maxSpeed: a.pace ?? a.speed, maxAcceleration: a.acceleration,
            separation: a.separation, quality: a.avoidance);
        if (a.index < 0) continue;
        _inCrowd.add(a);
        a
          ..appliedVersion = -1
          ..appliedSpeed = a.pace ?? a.speed;
      } else if (!a.onLink && e.hasComponent<CharacterBody3DComponent>()) {
        // its body moved it: the crowd takes it from there
        nav.syncAgent(a.index, x, y, z);
      }
      final speed = a.pace ?? a.speed;
      if (a.appliedSpeed != speed) {
        nav.setAgentSpeed(a.index, speed, a.acceleration);
        a.appliedSpeed = speed;
      }
      if (a.appliedVersion != a.destinationVersion) {
        a.appliedVersion = a.destinationVersion;
        final d = a.destination;
        if (d == null) {
          nav.stopAgent(a.index);
        } else {
          final (dx, dy, dz) = NavSpace.toRecast(d.x, d.y, d.z, world.floatingOrigin.offset);
          a.pathFailed = !nav.setAgentTarget(a.index, dx, dy, dz);
        }
      }
    }
    // gone with their entities: out of the crowd, their slots free again
    _inCrowd.removeWhere((a) {
      if (a.seenStep == _step) return false;
      if (a.index >= 0) nav.removeAgent(a.index);
      a.index = -1;
      return true;
    });
  }

  void _agentsAfter(NavWorld nav, double dt) {
    final slots = nav.readAgents();
    const stride = NavAgentSlot.stride;
    for (final e in world.query([NavAgent3DComponent, TransformComponent])) {
      final a = e.getComponent<NavAgent3DComponent>()!;
      if (!e.isActive || a.index < 0 || (a.index + 1) * stride > slots.length) continue;
      final o = a.index * stride;
      if (slots[o] == 0) continue;
      final state = slots[o + NavAgentSlot.state].round();
      final target = slots[o + NavAgentSlot.targetState].round();
      _pointToEngine(slots, o + NavAgentSlot.position, a.position);
      _directionToEngine(slots, o + NavAgentSlot.velocity, a.velocity);
      _directionToEngine(slots, o + NavAgentSlot.desiredVelocity, a.desiredVelocity);
      _pointToEngine(slots, o + NavAgentSlot.corner, a.nextCorner);
      a
        ..onLink = state == NavAgentSlot.onLink
        ..remainingDistance = slots[o + NavAgentSlot.remaining]
        ..hasPath = target == 2 || target == 3 || target == 4 || target == 5;
      if (target == 1) a.pathFailed = true;
      a.reached = a.destination != null && a.hasPath && a.remainingDistance <= a.stoppingDistance;

      final t = e.getComponent<TransformComponent>()!;
      final body = e.getComponent<CharacterBody3DComponent>();
      if (a.drive) {
        if (body != null) {
          if (a.onLink) {
            // carried along the link: a teleport each step (the body starts
            // from rest where it is put)
            t.position.setFrom(a.position);
            body.moveVelocity.setZero();
          } else if (a.reached || a.destination == null) {
            body.moveVelocity.setZero();
          } else {
            body.moveVelocity.setValues(a.velocity.x, 0, a.velocity.z);
          }
        } else {
          t
            ..capturePrevious()
            ..position.setFrom(a.position);
        }
      }
      final place = a.facingPlace;
      if (place != null || a.faceMovement) {
        final vx = place == null ? a.velocity.x : place.x - t.position.x;
        final vz = place == null ? a.velocity.z : place.z - t.position.z;
        if (vx * vx + vz * vz > (place == null ? 0.04 : 1e-6)) {
          final want = math.atan2(vx, vz);
          if (!a.facingKnown) {
            // Where it stands facing, before it turns to a place.
            a
              ..facing = place == null ? want : _facingOf(t, a)
              ..facingKnown = true;
          }
          final delta = (want - a.facing + math.pi) % (2 * math.pi) - math.pi;
          final step = (place == null ? a.turnSpeed : a.facingSpeed) * dt;
          a.facing += delta.abs() <= step ? delta : step * delta.sign;
          _q.setAxisAngle(0, 1, 0, a.facing + a.facingOffset);
          t.setRotation(_q);
        }
      }
    }
  }

  static double _facingOf(TransformComponent t, NavAgent3DComponent a) {
    final q = Quaternion.identity();
    t.rotationInto(q);
    // +Z turned by it, less its model's offset.
    final x = 2 * (q.x * q.z + q.w * q.y);
    final z = 1 - 2 * (q.x * q.x + q.y * q.y);
    return math.atan2(x, z) - a.facingOffset;
  }

  /// A place from Recast's true coordinates into the world's.
  void _pointToEngine(Float32List s, int at, Vector3 out) {
    final (x, y, z) = NavSpace.toEngine(s[at], s[at + 1], s[at + 2], world.floatingOrigin.offset);
    out.setValues(x, y, z);
  }

  /// A velocity (a direction): turned, not moved by the origin.
  static void _directionToEngine(Float32List s, int at, Vector3 out) {
    final (x, y, z) = NavSpace.toEngine(s[at], s[at + 1], s[at + 2]);
    out.setValues(x, y, z);
  }

  // ── queries, in engine space ──

  final Float32List _path = Float32List(NavWorld.maxPathPoints * 3);
  final Uint8List _pathFlags = Uint8List(NavWorld.maxPathPoints);

  /// A path from [from] to [to] (engine space) as corner points; empty when
  /// there is none (or the navmesh is not ready). [partial] (when given)
  /// says whether it stops short.
  List<Vector3> findPath(Vector3 from, Vector3 to, {List<bool>? partial}) {
    final nav = _nav;
    if (nav == null) return const [];
    final (ax, ay, az) = NavSpace.toRecast(from.x, from.y, from.z, world.floatingOrigin.offset);
    final (bx, by, bz) = NavSpace.toRecast(to.x, to.y, to.z, world.floatingOrigin.offset);
    final n = nav.findPath(ax, ay, az, bx, by, bz, _path, flags: _pathFlags);
    partial?.add(nav.lastPathPartial);
    return [
      for (var i = 0; i < n; i++)
        () {
          final (x, y, z) = NavSpace.toEngine(_path[i * 3], _path[i * 3 + 1], _path[i * 3 + 2], world.floatingOrigin.offset);
          return Vector3(x, y, z);
        }(),
    ];
  }

  /// The navmesh point nearest [p] (engine space), or null.
  Vector3? nearest(Vector3 p, {double reach = 2}) {
    final (x, y, z) = NavSpace.toRecast(p.x, p.y, p.z, world.floatingOrigin.offset);
    final r = _nav?.nearest(x, y, z, ex: reach, ey: reach * 2, ez: reach);
    if (r == null) return null;
    final (ex, ey, ez) = NavSpace.toEngine(r.$1, r.$2, r.$3, world.floatingOrigin.offset);
    return Vector3(ex, ey, ez);
  }

  /// A random reachable navmesh point within [radius] of [around].
  Vector3? randomPoint(Vector3 around, double radius, {int seed = 1}) {
    final (x, y, z) = NavSpace.toRecast(around.x, around.y, around.z, world.floatingOrigin.offset);
    final r = _nav?.randomPoint(x: x, y: y, z: z, radius: radius, seed: seed);
    if (r == null) return null;
    final (ex, ey, ez) = NavSpace.toEngine(r.$1, r.$2, r.$3, world.floatingOrigin.offset);
    return Vector3(ex, ey, ez);
  }

  /// Whether walking straight from [from] to [to] stays on the navmesh.
  bool walkable(Vector3 from, Vector3 to) {
    final nav = _nav;
    if (nav == null) return false;
    final (ax, ay, az) = NavSpace.toRecast(from.x, from.y, from.z, world.floatingOrigin.offset);
    final (bx, by, bz) = NavSpace.toRecast(to.x, to.y, to.z, world.floatingOrigin.offset);
    return nav.raycast(ax, ay, az, bx, by, bz) == null;
  }

  @override
  void dispose() {
    _generation++;
    _nav?.dispose();
    _nav = null;
    super.dispose();
  }
}
