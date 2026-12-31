# Changelog

## 0.2.0-beta.1

Requires just_game_engine ^2.3.0, for its behaviour trees.

### Added

- Behaviour trees walk the navmesh: a character with a `NavAgent3DComponent` goes round walls (`NavMover`). Four nodes for them: Find cover, Find where to peek, Leave cover, While in cover (`within` says how far it may step out).
- `NavigationSystem.covers` (`NavCovers`): picks the best cover from a threat, keeps it for one agent, and finds where to peek from it.
- `NavAgent3DComponent.face` and `stopFacing`: it looks at one place while it walks to another. `pace`: how fast it walks for now, over its own `speed`.

## 0.1.0-beta.1

### Added

- `NavMesh3DComponent`, `NavAgent3DComponent`, `NavObstacle3DComponent`, `NavLink3DComponent` and `NavArea3DComponent`, with their definitions (saved in scenes, edited in the inspector).
- `NavigationSystem`: reads a baked navmesh or bakes one from the scene's static colliders in another isolate; carves obstacles; steps Detour's crowd and drives agents' character bodies; finds cover points.
- `NavMeshGeometry`: a scene's static colliders as Recast's input.
- Through a shift of the world's floating origin, the navmesh, its carved obstacles and the crowd stay in true coordinates (`NavSpace.origin`): nothing is baked or carved again, agents walk on to where they were going, and paths and cover are found in the shifted world. `NavAgent3DComponent`'s destination and `NavObstacle3DComponent`'s carved place move with the world.
- `NavMeshRenderProvider`: the navmesh and its cover points, drawn while switched on.
- `NavCover` and `NavCoverPoint`: low and high cover along the navmesh's walls. `NavMesh3DComponent.findCover` (on by default) turns finding them off for a level nobody takes cover in.
- `NavigationModule` (`package:just_navigation_kit/editor.dart`): palette pieces; in the NavMesh's inspector card, Bake (under its fields and in its header) and what is loaded and baked, in the editor's colours; icons and markers.
- `NavigationKit.fieldTypes` (an obstacle's shape, a link's kind), registered with the definitions.
- `NavigationSystem` loads the navmesh and hands it over to be drawn while paused (the editor), takes agents and obstacles whose entities went out of the crowd and the navmesh, and forgets cover points with the navmesh they were found on.
