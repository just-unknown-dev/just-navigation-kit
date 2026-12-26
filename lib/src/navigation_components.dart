import 'dart:math' as math;
import 'dart:typed_data';

import 'package:just_game_engine/just_game_engine.dart';
import 'package:just_recast/just_recast.dart' show NavMeshBake;

/// Where a [NavMesh3DComponent]'s navmesh is.
enum NavMeshStatus {
  /// Not started.
  idle,

  /// Reading the baked file.
  loading,

  /// Baking from the scene's static colliders.
  baking,

  /// Ready: agents walk on it.
  ready,

  /// It could not be loaded or baked ([NavMesh3DComponent.message] says why).
  failed,
}

/// A [NavObstacle3DComponent]'s outline.
enum NavObstacleShape { box, cylinder }

/// What a [NavLink3DComponent] is: how an agent crosses it.
enum NavLinkKind { jump, drop, vault, ladder }

/// Area ids the kit gives: 1 is plain ground; areas a [NavArea3DComponent]
/// marks use 2-9 or 14-62 (0 makes it unwalkable); links get their kind's.
abstract final class NavAreas {
  static const int notWalkable = 0;
  static const int ground = 1;
  static const int jump = 10, drop = 11, vault = 12, ladder = 13;

  /// The area a link of [kind] is.
  static int ofLink(NavLinkKind kind) => switch (kind) {
    NavLinkKind.jump => jump,
    NavLinkKind.drop => drop,
    NavLinkKind.vault => vault,
    NavLinkKind.ladder => ladder,
  };
}

/// A scene's navmesh: baked from its static colliders (every entity with a
/// `Collider3DComponent` whose body is static or that has none), with its
/// [NavArea3DComponent] volumes and [NavLink3DComponent] links, or loaded
/// from [navmeshPath]. One a scene, on an entity at the origin.
/// `NavigationSystem` runs it.
class NavMesh3DComponent extends Component {
  NavMesh3DComponent({
    this.navmeshPath = '',
    this.bakeOnLoad = true,
    this.agentRadius = 0.35,
    this.agentHeight = 1.8,
    this.agentMaxClimb = 0.45,
    this.agentMaxSlope = 45,
    this.cellSize = 0.2,
    this.cellHeight = 0.1,
    this.tileSize = 48,
    this.maxAgents = 48,
    this.maxObstacles = 256,
    this.findCover = true,
    this.showNavMesh = false,
    this.showCoverPoints = false,
  });

  /// The baked navmesh file (`.navmesh`, from the editor's Bake); empty, or
  /// not there: baked when the scene loads if [bakeOnLoad].
  String navmeshPath;

  /// Whether to bake when there is no file (a few milliseconds to a second,
  /// off the frame).
  bool bakeOnLoad;

  /// The widest and tallest agent; the highest step and steepest slope
  /// (degrees) it walks.
  double agentRadius, agentHeight, agentMaxClimb, agentMaxSlope;

  /// The voxels the navmesh is baked at: finer fits tighter and bakes
  /// slower.
  double cellSize, cellHeight;

  /// Cells per tile side: a moving obstacle rebuilds only its tiles.
  int tileSize;

  /// Crowd agents and moving obstacles at once.
  int maxAgents, maxObstacles;

  /// Whether to find cover points along its walls (for soldiers taking
  /// cover): off for a level nobody takes cover in, which saves the rays.
  bool findCover;

  /// Draws the navmesh over the scene.
  bool showNavMesh;

  /// Draws its cover points (low amber, high coral).
  bool showCoverPoints;

  // ── Run time ──
  NavMeshStatus status = NavMeshStatus.idle;

  /// Why it [NavMeshStatus.failed].
  String message = '';

  /// The last bake, when it was baked here.
  NavMeshBake? lastBake;

  /// Goes up whenever the navmesh's shape changes (a load, a bake, an
  /// obstacle's tiles rebuilt): what draws it draws again.
  int revision = 0;

  /// While [showNavMesh]: its triangles (Recast space, 9 floats each) and
  /// their areas, as of [debugRevision].
  Float32List? debugTriangles;
  Uint8List? debugAreas;
  int debugRevision = -1;

  /// The world's floating origin as [debugTriangles] were taken: what
  /// brings them from Recast's true coordinates into the world's.
  final Vector3 debugOrigin = Vector3.zero();

  /// While [showCoverPoints]: each cover point's x, y, z (engine space) and
  /// 1 for low, 0 for high, as of [coverRevision].
  Float32List? debugCover;
  int coverRevision = 0;
}

/// An agent walking the navmesh: given a [destination], it finds the way and
/// steers round walls, obstacles and other agents (Detour's crowd). With a
/// `CharacterBody3DComponent` and [drive], its body walks (so it climbs
/// steps and collides as a player does); without one, [drive] moves its
/// transform. Crossing a [NavLink3DComponent] it is carried along the link
/// ([onLink]).
class NavAgent3DComponent extends Component implements ShiftsWithOrigin {
  NavAgent3DComponent({
    this.speed = 3.5,
    this.acceleration = 10,
    this.radius = 0.35,
    this.height = 1.8,
    this.separation = 2,
    this.avoidance = 2,
    this.stoppingDistance = 0.4,
    this.drive = true,
    this.faceMovement = true,
    this.turnSpeed = 10,
    this.facingOffset = math.pi,
  });

  /// Top speed (m/s) and how fast it gets there (m/s²).
  double speed, acceleration;

  /// Its size for avoidance.
  double radius, height;

  /// How hard it keeps from other agents (0: not at all).
  double separation;

  /// Avoidance quality 0-3 (3 is best and dearest).
  int avoidance;

  /// How near the destination counts as there.
  double stoppingDistance;

  /// Whether the kit moves it (its body, or its transform).
  bool drive;

  /// Whether it turns to face where it walks (at [turnSpeed] radians a
  /// second, its model's front [facingOffset] from its forward).
  bool faceMovement;
  double turnSpeed;
  double facingOffset;

  // ── Run time ──
  Vector3? _destination;

  /// The world moved back by [by]: where it is going, with it (the crowd,
  /// in true coordinates, is still going there).
  @override
  void shiftOrigin(Vector3 by) {
    _destination?.sub(by);
    _facingPlace?.sub(by);
  }

  int _version = 0;

  /// Where it is going; null when it stands.
  Vector3? get destination => _destination;

  /// Sends it to [to] (the nearest navmesh point to it).
  void setDestination(Vector3 to) {
    final d = _destination;
    if (d != null && d.distanceToSquared(to) < 0.0025) return;
    _destination = Vector3.copy(to);
    _version++;
  }

  /// Stops it where it is.
  void stop() {
    if (_destination == null) return;
    _destination = null;
    _version++;
  }

  /// How fast it walks for now, for one that sometimes runs; null for
  /// [speed].
  double? pace;

  Vector3? _facingPlace;

  /// What it was told to [face]; null when it faces its way.
  Vector3? get facingPlace => _facingPlace;

  /// How fast it turns to [facingPlace], radians a second.
  double facingSpeed = 10;

  /// Has it turn to face [place] and go on facing it, walking or not, until
  /// [stopFacing].
  void face(Vector3 place, {double? speed}) {
    (_facingPlace ??= Vector3.zero()).setFrom(place);
    facingSpeed = speed ?? turnSpeed;
  }

  /// Lets it face its way again.
  void stopFacing() => _facingPlace = null;

  /// Bumped by each [setDestination] or [stop] (what the system applies).
  int get destinationVersion => _version;

  /// Its crowd slot; -1 while it has none.
  int index = -1;
  int appliedVersion = -1;
  double? appliedSpeed;

  /// The navigation step that last saw it (one that did not was removed).
  int seenStep = -1;

  /// Where the crowd has it, its velocity, the velocity it wants, the next
  /// corner of its path (engine space).
  final Vector3 position = Vector3.zero();
  final Vector3 velocity = Vector3.zero();
  final Vector3 desiredVelocity = Vector3.zero();
  final Vector3 nextCorner = Vector3.zero();

  /// How far it still has to go (along the ground, straight).
  double remainingDistance = 0;

  /// Whether it is crossing an off-mesh link (a jump, a drop, a vault).
  bool onLink = false;

  /// Whether it has a way to its destination, is there, or found none.
  bool hasPath = false;
  bool reached = false;
  bool pathFailed = false;

  /// Which way it faces (radians about the up axis, 0 along +Z).
  double facing = 0;
  bool facingKnown = false;
}

/// Something that moves and cuts the navmesh while it stands: a crate, a
/// door, a parked car. Its tiles are rebuilt (a few a step) when it is
/// added, moves more than [moveThreshold] or turns, and when it goes.
/// Static geometry needs none of this — it is baked in.
class NavObstacle3DComponent extends Component implements ShiftsWithOrigin {
  NavObstacle3DComponent({
    this.shape = NavObstacleShape.box,
    Vector3? size,
    this.moveThreshold = 0.25,
  }) : size = size ?? Vector3(1, 1, 1);

  NavObstacleShape shape;

  /// Its size (a box's; a cylinder's: x is its width, y its height).
  Vector3 size;

  /// How far it moves before its tiles are rebuilt.
  double moveThreshold;

  // ── Run time ──
  int handle = 0;
  final Vector3 placedAt = Vector3.zero();

  /// The world moved back by [by]: where it was carved, with it — it has
  /// not moved, so it is not carved again.
  @override
  void shiftOrigin(Vector3 by) => placedAt.sub(by);
  double placedYaw = 0;

  /// The navigation step that last saw it (one that did not was removed).
  int seenStep = -1;
}

/// A way across that the navmesh does not have: a jump to a ledge, a drop
/// from a catwalk, a vault over a low wall, a ladder. From its entity to
/// the entity named [end] (or [offset] from it, turned as its entity is).
/// Baked into the navmesh.
class NavLink3DComponent extends Component {
  NavLink3DComponent({
    this.kind = NavLinkKind.jump,
    this.end = '',
    Vector3? offset,
    this.bidirectional = true,
    this.radius = 0.5,
    this.cost = 2,
  }) : offset = offset ?? Vector3(0, 0, 2);

  NavLinkKind kind;

  /// The entity it leads to; empty: [offset].
  String end;
  Vector3 offset;

  /// Whether it is crossed both ways (a drop is one way).
  bool bidirectional;

  /// How near its ends an agent must be to take it.
  double radius;

  /// What crossing it costs, as a multiple of walking as far.
  double cost;
}

/// A box of the navmesh with an area of its own: [area] 0 cuts it out (no
/// walking there), others make it dearer or cheaper by [cost] (paths prefer
/// cheap ground: a danger zone, a road). Turned about the up axis as its
/// entity is. Baked into the navmesh.
class NavArea3DComponent extends Component {
  NavArea3DComponent({this.area = 2, Vector3? size, this.cost = 3}) : size = size ?? Vector3(4, 3, 4);

  int area;
  Vector3 size;
  double cost;
}
