// Behaviour trees on the navmesh: walking round walls, facing one thing
// while walking to another, cover that hides from a threat and is one
// agent's, and where to peek from.
import 'package:flutter_test/flutter_test.dart';
import 'package:just_game_engine/just_game_engine.dart';
import 'package:just_game_engine/just_game_engine_3d.dart';
import 'package:just_navigation_kit/just_navigation_kit.dart';

Entity _block(
  World world,
  String name,
  double x,
  double y,
  double z,
  double w,
  double h,
  double d,
) => world.createEntityWithComponents([
  TransformComponent(position: Vector3(x, y, z)),
  Collider3DComponent(shape: Collider3DShape.box, size: Vector3(w, h, d)),
  RigidBody3DComponent(bodyType: Body3DType.static),
], name: name);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late World world;
  late NavigationSystem nav;
  late Physics3DWorld physics;
  final jolt = JoltPhysicsEngine();

  Future<void> run(double seconds) async {
    for (var t = 0.0; t < seconds; t += 1 / 60) {
      world.update(1 / 60);
      await Future<void>.delayed(Duration.zero);
    }
  }

  Future<void> until(bool Function() done, {double most = 15}) async {
    for (var t = 0.0; t < most && !done(); t += 1 / 60) {
      world.update(1 / 60);
      await Future<void>.delayed(Duration.zero);
    }
  }

  Entity guard(double x, double z, BtNode root) =>
      world.createEntityWithComponents([
        TransformComponent(position: Vector3(x, 0, z)),
        NavAgent3DComponent(speed: 4, acceleration: 30),
        BehaviorTreeComponent.of(root, ticksPerSecond: 20, seed: 1),
      ]);

  setUp(() async {
    physics = jolt.createWorld(Physics3DWorldSettings());
    world = World()
      ..sceneMode = SceneMode.threeD
      ..context.installAll([NavigationKit.extension])
      ..initialize()
      ..addSystem(Physics3DSystem(physics))
      ..addSystem(BehaviorTreeSystem());
    nav = NavigationSystem(read: (_) async => null);
    world.addSystem(nav);
    // A 40 m floor; a high wall at z 0 from x -4 to 4, a pillar to either
    // side of it, and a low wall at z 8.
    _block(world, 'Floor', 0, 0.5, 0, 40, 1, 40);
    _block(world, 'High', 0, -1.5, 0, 8, 3, 1);
    _block(world, 'Left', -11, -1.5, 0, 3, 3, 1);
    _block(world, 'Right', 11, -1.5, 0, 3, 3, 1);
    _block(world, 'Low', 0, -0.6, 8, 6, 1.2, 0.6);
    world.createEntityWithComponents([
      TransformComponent(),
      NavMesh3DComponent(),
    ]);
    for (var i = 0; i < 400 && nav.coverPoints.isEmpty; i++) {
      world.update(1 / 60);
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(nav.coverPoints, isNotEmpty, reason: nav.navMesh?.message);
  });
  tearDown(() {
    world.dispose();
    physics.dispose();
  });

  test('walks round a wall, at the speed it is told', () async {
    final e = guard(0, 4, BtMoveTo('post', speed: 8));
    final a = e.getComponent<NavAgent3DComponent>()!;
    final c = e.getComponent<BehaviorTreeComponent>()!
      ..blackboard['post'] = Vector3(0, 0, -6);
    final p = e.getComponent<TransformComponent>()!.position;
    var widest = 0.0, fastest = 0.0, there = false;
    await until(() {
      if (p.x.abs() > widest) widest = p.x.abs();
      if (a.velocity.length > fastest) fastest = a.velocity.length;
      return there = c.lastStatus == BtStatus.success;
    });
    expect(there, isTrue, reason: 'at $p');
    expect(p.distanceTo(Vector3(0, 0, -6)), lessThan(1));
    expect(widest, greaterThan(4), reason: 'round it, not through it');
    expect(fastest, greaterThan(6));
    c.enabled = false;
    await run(0.1);
    expect(a.pace, isNull);
    expect(a.speed, 4, reason: 'its own is as it was');
    expect(a.destination, isNull);
  });

  test('faces what it looks at while it walks elsewhere', () async {
    final e = guard(
      -10,
      12,
      BtParallel()..children = [BtMoveTo('post'), BtFace('gate', keep: true)],
    );
    e.getComponent<BehaviorTreeComponent>()!
      ..blackboard['post'] = Vector3(10, 0, 12)
      ..blackboard['gate'] = Vector3(0, 0, 200);
    await run(2);
    expect(e.getComponent<NavAgent3DComponent>()!.velocity.x, greaterThan(2));
    final faces = Vector3.zero();
    world.context.ai.moverOf(world, e).directionOf(world, e, faces);
    expect(faces.z, greaterThan(0.95));
    e.getComponent<BehaviorTreeComponent>()!.enabled = false;
    await run(0.1);
    expect(e.getComponent<NavAgent3DComponent>()!.facingPlace, isNull);
  });

  test('gives up where there is no way', () async {
    final e = guard(-10, 12, BtMoveTo('post', within: 0.3));
    final c = e.getComponent<BehaviorTreeComponent>()!
      ..blackboard['post'] = Vector3(300, 0, 0);
    await until(() => c.lastStatus == BtStatus.failure, most: 20);
    expect(c.lastStatus, BtStatus.failure);
  });

  test('wanders to places on the navmesh', () async {
    final e = guard(-10, 12, BtFindPlace('place', radius: 6));
    await run(0.2);
    final place = e.getComponent<BehaviorTreeComponent>()!.blackboard.place(
      'place',
    )!;
    expect(nav.nearest(place, reach: 0.2), isNotNull);
  });

  test('takes cover that hides it, each its own, and peeks from it', () async {
    final threat = Vector3(0, 0, -14);
    BtNode tree() => BtSequence()
      ..children = [
        FindCover(from: 'threat', range: 14),
        BtMoveTo('cover'),
        FindPeek(at: 'threat'),
        BtWait(60),
      ];
    final guards = [
      for (final x in [-3.0, 0.0, 3.0]) guard(x, 5, tree()),
    ];
    for (final g in guards) {
      g.getComponent<BehaviorTreeComponent>()!.blackboard['threat'] = threat;
    }
    bool settled() => guards.every(
      (g) => g.getComponent<BehaviorTreeComponent>()!.blackboard.has('peek'),
    );
    await until(settled);
    expect(
      settled(),
      isTrue,
      reason:
          '${[for (final g in guards) g.getComponent<BehaviorTreeComponent>()!.blackboard.toMap()]}',
    );
    final held = [for (final g in guards) nav.covers.of(g)!];
    expect(held.toSet(), hasLength(3), reason: 'each its own');
    for (final (i, g) in guards.indexed) {
      expect(held[i].takenBy, same(g));
      expect(nav.covers.hides(g, threat), isTrue);
      expect(
        nav.covers.hides(g, Vector3(0, 0, 30)),
        isFalse,
        reason: 'its back is open',
      );
      final peek = g.getComponent<BehaviorTreeComponent>()!.blackboard.place(
        'peek',
      )!;
      expect(peek.distanceTo(held[i].position), lessThan(1.2));
    }
    world.destroyEntity(guards.first);
    await run(0.1);
    expect(nav.covers.held, 2);
    expect(held.first.takenBy, isNull);
  });

  test(
    'its cover is its own through a new navmesh and a shifted world',
    () async {
      final e = guard(
        0,
        3,
        BtSequence()
          ..children = [FindCover(from: 'threat', range: 14), BtWait(60)],
      );
      e.getComponent<BehaviorTreeComponent>()!.blackboard['threat'] = Vector3(
        0,
        0,
        -14,
      );
      await until(() => nav.covers.of(e) != null, most: 2);
      final before = Vector3.copy(nav.covers.of(e)!.position);
      world.createEntityWithComponents([
        TransformComponent(position: Vector3(12, -0.5, 12)),
        NavObstacle3DComponent(size: Vector3(2, 1, 2)),
      ]);
      await run(3);
      expect(nav.covers.of(e)!.position.distanceTo(before), lessThan(0.1));
      expect(nav.coverPoints, contains(same(nav.covers.of(e))));
      world.floatingOrigin.shift(Vector3(1024, 0, 0));
      await run(1);
      expect(nav.covers.of(e)!.position.x, closeTo(before.x - 1024, 0.1));
    },
  );

  test('the nodes are there for trees from files', () {
    final types = world.context.ai.nodes;
    for (final t in ['findCover', 'findPeek', 'leaveCover', 'inCover']) {
      expect(types.find(t), isNotNull, reason: t);
    }
  });
}
