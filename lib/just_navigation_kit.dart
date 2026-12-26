/// Navigation for just_game_engine's 3-D scenes on Recast Navigation
/// (`just_recast`): a navmesh baked from a scene's static colliders, agents
/// that walk it in a crowd with local avoidance, moving obstacles, off-mesh
/// links (jumps, drops, vaults, ladders), areas of their own cost, path and
/// raycast queries, and cover points along its walls.
library;

export 'src/cover_points.dart';
export 'src/nav_ai.dart' show FindCover, FindPeek, NavMover;
export 'src/nav_covers.dart';
export 'src/navigation_components.dart';
export 'src/navigation_kit.dart';
export 'src/navigation_system.dart';
export 'src/navmesh_geometry.dart';
export 'src/navmesh_render.dart';
export 'package:just_recast/just_recast.dart' show NavWorld, NavMeshBake, NavMeshConfig, NavMeshInput, Recast;
