import 'package:flutter_test/flutter_test.dart';
import 'package:just_game_engine/just_game_engine.dart';
import 'package:just_game_engine/just_game_engine_3d.dart';
import 'package:just_navigation_kit/just_navigation_kit.dart';

/// A static box from x0..x1, z0..z1, h0..h1 (heights up; +Y is down).
Entity block(World w, String n, double x0, double x1, double z0, double z1, double h0, double h1) =>
    w.createEntityWithComponents([
      TransformComponent(position: Vector3((x0 + x1) / 2, -(h0 + h1) / 2, (z0 + z1) / 2)),
      Collider3DComponent(shape: Collider3DShape.box, size: Vector3(x1 - x0, h1 - h0, z1 - z0)),
      RigidBody3DComponent(bodyType: Body3DType.static),
    ], name: n);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late World world;
  late NavigationSystem nav;

  setUp(() {
    world = World()
      ..context.installAll([NavigationKit.extension])
      ..initialize();
    nav = NavigationSystem(read: (_) async => null);
    world.addSystem(nav);
    block(world, 'Ground', -20, 20, -20, 20, -1, 0);
  });
  tearDown(() => world.dispose());

  Future<void> bake() async {
    world.createEntityWithComponents([TransformComponent(), NavMesh3DComponent()], name: 'Navigation');
    for (var i = 0; i < 400 && nav.navWorld == null; i++) {
      world.update(1 / 60);
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(nav.navWorld, isNotNull, reason: nav.navMesh?.message);
  }

  bool reaches(Vector3 to) {
    final top = nav.nearest(to, reach: 0.6);
    if (top == null) return false;
    final partial = <bool>[];
    final path = nav.findPath(Vector3(0, 0, -15), top, partial: partial);
    return path.isNotEmpty && !partial.single;
  }

  test('a tall, steep flight of stairs reaches its landing', () async {
    // 26 steps rising 5.3 m in 8 m: 0.204 m risers, 0.31 m treads, each
    // within the 0.45 m climb (two risers fall in one 0.4 m span of cells)
    block(world, 'Landing', -1.5, 1.5, 4, 7, 5.0, 5.3);
    world.createEntityWithComponents([
      TransformComponent(position: Vector3(0, -5.3 / 2, 0)),
      Stairs3DComponent(width: 1.6, height: 5.3, depth: 8, steps: 26),
      Collider3DComponent(shape: Collider3DShape.matchShape),
      RigidBody3DComponent(bodyType: Body3DType.static),
    ], name: 'Stairs');
    await bake();
    expect(reaches(Vector3(0, -5.3, 5.5)), isTrue);
  });

  test('a ledge higher than the climb is still a ledge', () async {
    block(world, 'Plinth', -2, 2, 2, 6, 0, 1.0);
    await bake();
    expect(nav.nearest(Vector3(0, -1.0, 4), reach: 0.3), isNotNull, reason: 'its top is walkable');
    expect(reaches(Vector3(0, -1.0, 4)), isFalse, reason: 'but 1 m is too high to step up');
  });
}
