# just_navigation_kit

3-D navigation for `just_game_engine`: a navmesh baked from a scene's static colliders, path queries, a crowd of agents that steer round each other, obstacles that move, links (jumps, drops, vaults, ladders), areas that cost more or cut the navmesh, and cover points for AI. It runs on Recast and Detour 1.6.0 (zlib), built natively by `just_recast`.

It runs where the engine's 3-D does: Windows, macOS, Linux, Android and iOS. The app's pubspec builds the native code:

```yaml
hooks:
  user_defines:
    just_jolt:
      build: true
    just_recast:
      build: true
```

```dart
final engine = Engine(config: EngineConfig(
  extensions: [NavigationKit.extension],
  services: [Graphics3D(), Physics3D()],
));
await engine.initialize();
for (final system in NavigationKit.systems(engine)) {
  engine.world.addSystem(system);
}
```

Characters with a behaviour tree (`BehaviorTreeComponent`) walk the navmesh by themselves once they have a `NavAgent3DComponent`, and can find cover and peek from it.

| Component | Goes on | Does |
|---|---|---|
| `NavMesh3DComponent` | one entity a scene, at the origin | the navmesh: read from `navmeshPath`, or baked from the scene when there is no file (`bakeOnLoad`); agent size, cell size, tile size; whether to find cover points (`findCover`); switches to see it and its cover points |
| `NavAgent3DComponent` | a character (with `CharacterBody3DComponent`, or just a transform) | walks to `setDestination(...)` along the navmesh, steering round other agents; drives its body, turns it to face where it goes |
| `NavObstacle3DComponent` | a crate, a barrel, a vehicle | cuts the navmesh where it stands (a box or a cylinder), again when it moves or turns |
| `NavLink3DComponent` | a ledge, a gap, low cover | a jump, drop, vault or ladder from here to `end` (an entity) or `offset`; one way or both |
| `NavArea3DComponent` | a box in the scene | an area: 0 cuts the navmesh (no-go), others cost `cost` times as much to cross |

## Baking

The navmesh is baked from static colliders: boxes, spheres, capsules, cylinders, hulls, meshes, height fields and the shapes entities are drawn as (`matchShape`: ramps, stairs and the rest). Dynamic and kinematic bodies, characters, sensors and obstacles are left out. The bake runs in another isolate and is tiled, so the frame never waits for it; a 100 × 100 m level bakes in well under 2 s on a desktop.

Bake in the editor (the NavMesh's card in the inspector: **Bake navmesh**, under its fields or in its header, writes `assets/navmesh/<name>.navmesh` into the project) and list `assets/navmesh/` in the pubspec: the game then loads the file in a few milliseconds. A scene with no file bakes when it loads, when `bakeOnLoad` is on. The navmesh loads and shows (**Show navmesh**) while a scene is paused or being edited too.

Stairs are walkable when each step is within **Step height** (`agentMaxClimb`), however steep the flight: the bake keeps Recast's ledge test (a drop to a neighbour higher than a step) but not its steep-slope test, which on a steep flight (26 steps rising 5.3 m in 8 m) unmarked whole rows of steps. How steep a surface may be is **Max slope**'s to say.

## Queries

`NavigationSystem` (`world.getSystem<NavigationSystem>()`), once `navWorld` is not null:

- `findPath(from, to, partial:)`: the corners of the shortest path (engine space), and whether it stops short;
- `walkable(from, to)`: whether a straight walk along the navmesh gets there;
- `nearest(point)`, `randomPoint(around, radius)` (a point reachable from `around`);
- `coverPoints`: places beside something solid along the navmesh's walls, low (crouch behind, shoot over) or high (shoot round), found by raycasts once physics has the scene. `NavCoverPoint.facesAway(threat)` says whether one hides from a threat.

`navWorld` has the rest of Detour: raycasts along the navmesh, distance to the nearest wall, its wall edges, and the crowd's agents as one native array.

## Agents

An agent with a `CharacterBody3DComponent` is moved by its body (Jolt): each step the crowd is told where the body is, the crowd steers, and the body walks at the crowd's velocity, so it collides, steps and slides like any character. Across a link it is carried along the link. Without a body, its transform is moved.

Agents avoid each other with Detour's obstacle avoidance (`avoidance` 0–3, from cheapest to best) and keep `separation` apart. The crowd holds `NavMesh3DComponent.maxAgents` at once.

## Cost

Measured on a Windows desktop: a 40 × 40 m test level bakes in about 9 ms; the workspace's 100 × 100 m compound (two-storey buildings, stairs, ramps, a catwalk, containers) bakes in about 85 ms into 11 × 11 tiles, about 930 polygons and 143 KiB, with about 1,500 cover points; a path across it takes about 150 µs, a short one a few µs; with a dozen agents a step averages well under 0.1 ms. `NavigationSystem.lastStepSeconds` says what a step took.

## Editor

`import 'package:just_navigation_kit/editor.dart';` and add `NavigationModule()` to the editor's modules: palette pieces for the NavMesh, links, areas and obstacles; in the NavMesh's card, Bake and what is loaded (tiles, polygons, links, obstacles, agents, cover points) and what the last bake made; icons and markers in the scene.

## Licence

BSD 3-clause. Recast and Detour are zlib-licensed (© Mikko Mononen and contributors); see `just_recast`.
