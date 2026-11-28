import 'package:flutter_test/flutter_test.dart';
import 'package:just_game_engine/just_game_engine.dart';
import 'package:just_game_engine/just_game_engine_3d.dart';
import 'package:just_navigation_kit/just_navigation_kit.dart';

/// A static box collider centred at (x, y, z) (+Y down) of size (w, h, d).
Entity block(World world, String name, double x, double y, double z, double w, double h, double d) =>
    world.createEntityWithComponents([
      TransformComponent(position: Vector3(x, y, z)),
      Collider3DComponent(shape: Collider3DShape.box, size: Vector3(w, h, d)),
      RigidBody3DComponent(bodyType: Body3DType.static),
    ], name: name);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late World world;
  late NavigationSystem nav;

  /// Steps [world] at 60 a second for [seconds], letting the bake (another
  /// isolate) finish between steps.
  Future<void> run(double seconds) async {
    for (var t = 0.0; t < seconds; t += 1 / 60) {
      world.update(1 / 60);
      await Future<void>.delayed(Duration.zero);
    }
  }

  Future<void> ready() async {
    for (var i = 0; i < 400 && nav.navWorld == null; i++) {
      world.update(1 / 60);
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(nav.navWorld, isNotNull, reason: nav.navMesh?.message);
  }

  setUp(() {
    world = World()
      ..context.installAll([NavigationKit.extension])
      ..initialize();
    nav = NavigationSystem(read: (_) async => null);
    world.addSystem(nav);
    // a 40 x 40 m floor (its top at y 0), a wall across it at z 0 with a gap
    // at x 15..17
    block(world, 'Floor', 0, 0.5, 0, 40, 1, 40);
    block(world, 'Wall A', -2.5, -1.5, 0, 35, 3, 1);
    block(world, 'Wall B', 18.5, -1.5, 0, 3, 3, 1);
    world.createEntityWithComponents([
      TransformComponent(),
      NavMesh3DComponent(showNavMesh: true),
    ], name: 'Navigation');
  });
  tearDown(() => world.dispose());

  test('it bakes off the frame, from the static colliders', () async {
    await ready();
    final m = nav.navMesh!;
    expect(m.status, NavMeshStatus.ready);
    expect(m.lastBake!.triangles, greaterThan(20));
    expect(nav.navWorld!.stats.polygons, greaterThan(10));
    world.update(1 / 60); // the step after it is ready hands its triangles over
    expect(m.debugTriangles, isNotNull, reason: 'drawn while showNavMesh');
    // ignore: avoid_print
    print('BAKE ${m.lastBake}');
  });

  test('paused, as in the editor, it still loads the navmesh and hands it over to be drawn', () async {
    final m = world.query([NavMesh3DComponent]).single.getComponent<NavMesh3DComponent>()!;
    for (var i = 0; i < 400 && (nav.navWorld == null || m.debugTriangles == null); i++) {
      world.update(0);
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(nav.navWorld, isNotNull);
    expect(m.debugTriangles, isNotNull, reason: 'drawn while showNavMesh, paused or not');
  });

  test('an agent walks round the wall, through the gap', () async {
    final agent = world.createEntityWithComponents([
      TransformComponent(position: Vector3(-10, 0, 8)),
      NavAgent3DComponent(speed: 5, acceleration: 20),
    ], name: 'Agent');
    await ready();
    final a = agent.getComponent<NavAgent3DComponent>()!..setDestination(Vector3(-10, 0, -8));
    var crossedAt = double.nan;
    var lastZ = 8.0;
    for (var t = 0.0; t < 25 && !a.reached; t += 1 / 60) {
      world.update(1 / 60);
      final p = agent.getComponent<TransformComponent>()!.position;
      if (lastZ > 0 && p.z <= 0) crossedAt = p.x;
      lastZ = p.z;
    }
    expect(a.reached, isTrue, reason: 'at ${agent.getComponent<TransformComponent>()!.position}');
    expect(crossedAt, inInclusiveRange(15, 17), reason: 'through the gap');
  });

  test('the world shifting mid-walk: the agent goes on to the same place; an obstacle stays carved', () async {
    final agent = world.createEntityWithComponents([
      TransformComponent(position: Vector3(-10, 0, 8)),
      NavAgent3DComponent(speed: 5, acceleration: 20),
    ], name: 'Agent');
    world.createEntityWithComponents([
      TransformComponent(position: Vector3(10, -0.75, 10)),
      NavObstacle3DComponent(size: Vector3(2, 1.5, 2)),
    ], name: 'Crate');
    // one walked by its character body (no physics here: only the velocity
    // it is given is looked at)
    final walker = world.createEntityWithComponents([
      TransformComponent(position: Vector3(-12, 0, 8)),
      NavAgent3DComponent(speed: 5, acceleration: 20),
      CharacterBody3DComponent(),
    ], name: 'Walker');
    await ready();
    final a = agent.getComponent<NavAgent3DComponent>()!..setDestination(Vector3(-10, 0, -8));
    walker.getComponent<NavAgent3DComponent>()!.setDestination(Vector3(-12, 0, -8));
    await run(2);
    final obstacles = nav.navWorld!.stats.obstacles;
    world.floatingOrigin.shift(Vector3(1024, 0, -512));
    world.update(1 / 60);
    final told = walker.getComponent<CharacterBody3DComponent>()!.moveVelocity;
    expect(told.length, inInclusiveRange(0.5, 5.01), reason: 'walking at its own speed, not the shift: $told');
    for (var t = 0.0; t < 25 && !a.reached; t += 1 / 60) {
      world.update(1 / 60);
    }
    final p = agent.getComponent<TransformComponent>()!.position;
    expect(a.reached, isTrue, reason: 'at $p');
    expect(p.x, closeTo(-10 - 1024, 0.6), reason: 'where it was going, in the shifted world');
    expect(p.z, closeTo(-8 + 512, 0.6));
    expect(a.destination!.x, closeTo(-1034, 1e-9));
    expect(nav.navWorld!.stats.obstacles, obstacles, reason: 'not carved again');
    final partial = <bool>[];
    final path = nav.findPath(Vector3(-1034, 0, 520), Vector3(-1034, 0, 504), partial: partial);
    expect(partial.single, isFalse, reason: 'paths found in the shifted world');
    expect(path.first.x, closeTo(-1034, 0.5));
  });

  test('an obstacle in the gap closes the way until it moves off', () async {
    await ready();
    final crate = world.createEntityWithComponents([
      TransformComponent(position: Vector3(16, -0.75, 0)),
      NavObstacle3DComponent(size: Vector3(2.6, 1.5, 2)),
    ], name: 'Crate');
    await run(1);
    final partial = <bool>[];
    nav.findPath(Vector3(-10, 0, 8), Vector3(-10, 0, -8), partial: partial);
    expect(partial.single, isTrue, reason: 'the gap is shut');
    crate.getComponent<TransformComponent>()!.position.setValues(5, -0.75, 10);
    await run(1);
    partial.clear();
    final path = nav.findPath(Vector3(-10, 0, 8), Vector3(-10, 0, -8), partial: partial);
    expect(partial.single, isFalse, reason: 'open again');
    expect(path.length, greaterThan(2));
  });

  test('a destroyed agent leaves the crowd, a destroyed obstacle the navmesh', () async {
    await ready();
    final agent = world.createEntityWithComponents([
      TransformComponent(position: Vector3(-10, 0, 8)),
      NavAgent3DComponent(),
    ], name: 'Agent');
    final crate = world.createEntityWithComponents([
      TransformComponent(position: Vector3(16, -0.75, 0)),
      NavObstacle3DComponent(size: Vector3(2.6, 1.5, 2)),
    ], name: 'Crate');
    await run(0.5);
    expect(nav.navWorld!.stats.agents, 1);
    expect(nav.navWorld!.stats.obstacles, 1);
    world
      ..destroyEntity(agent)
      ..destroyEntity(crate);
    await run(0.5);
    expect(nav.navWorld!.stats.agents, 0);
    expect(nav.navWorld!.stats.obstacles, 0);
    final partial = <bool>[];
    nav.findPath(Vector3(-10, 0, 8), Vector3(-10, 0, -8), partial: partial);
    expect(partial.single, isFalse, reason: 'the gap is open again');
  });

  test('an area of 0 cuts the navmesh', () async {
    world.createEntityWithComponents([
      TransformComponent(position: Vector3(16, -1, 0)),
      NavArea3DComponent(area: 0, size: Vector3(3, 2, 3)),
    ], name: 'No go');
    await ready();
    final partial = <bool>[];
    nav.findPath(Vector3(-10, 0, 8), Vector3(-10, 0, -8), partial: partial);
    expect(partial.single, isTrue);
    expect(nav.walkable(Vector3(-10, 0, 8), Vector3(-5, 0, 8)), isTrue);
  });
}
