import 'dart:math' as math;

import 'package:just_game_engine/just_game_engine_3d.dart';
import 'package:just_recast/just_recast.dart';

import 'navmesh_geometry.dart';

/// A place an agent can hide: on the navmesh beside something solid.
class NavCoverPoint {
  NavCoverPoint(this.position, this.toWall, this.low);

  /// Where to stand (engine space, on the ground).
  final Vector3 position;

  /// Along the ground toward the cover (unit).
  final Vector3 toWall;

  /// Whether it is low (hide by crouching, shoot over it) or high (shoot
  /// round it).
  final bool low;

  /// Taken by an agent (a game's own bookkeeping).
  Object? takenBy;

  /// Whether it hides a body here from [threat] (a point, engine space): the
  /// cover is between them (within [maxAngle] radians of facing it).
  bool facesAway(Vector3 threat, {double maxAngle = 1.1}) {
    final dx = threat.x - position.x, dz = threat.z - position.z;
    final d = math.sqrt(dx * dx + dz * dz);
    if (d < 1e-3) return false;
    final cos = (dx * toWall.x + dz * toWall.z) / d;
    return cos >= math.cos(maxAngle);
  }
}

/// Finds cover points along the navmesh's walls: every [spacing] metres
/// along a wall edge, rays (through 3-D physics) toward the wall at a
/// crouching and a standing height tell whether something solid is there,
/// and how high: solid at the crouch's height only is low cover, at both is
/// high cover, at neither is a ledge or a drop (no cover).
abstract final class NavCover {
  static List<NavCoverPoint> find(
    NavWorld nav,
    Physics3DQueries rays, {
    double spacing = 1.5,
    double crouch = 0.9,
    double stand = 1.6,
    double reach = 0.9,
    double minEdge = 0.8,
    Vector3? worldOrigin,
  }) {
    final edges = nav.wallEdges();
    final out = <NavCoverPoint>[];
    final origin = Vector3.zero(), dir = Vector3.zero();
    for (var e = 0; e + 5 < edges.length; e += 6) {
      final (ax, ay, az) = NavSpace.toEngine(edges[e], edges[e + 1], edges[e + 2], worldOrigin);
      final (bx, by, bz) = NavSpace.toEngine(edges[e + 3], edges[e + 4], edges[e + 5], worldOrigin);
      final ex = bx - ax, ez = bz - az;
      final len = math.sqrt(ex * ex + ez * ez);
      if (len < minEdge) continue;
      // the wall is on one side of the edge: whichever side is off the navmesh
      var nx = -ez / len, nz = ex / len;
      final mx = (ax + bx) / 2, my = (ay + by) / 2, mz = (az + bz) / 2;
      final (rx, ry, rz) = NavSpace.toRecast(mx + nx * 0.3, my, mz + nz * 0.3, worldOrigin);
      final onMesh = nav.nearest(rx, ry, rz, ex: 0.05, ey: 0.5, ez: 0.05);
      if (onMesh != null) {
        nx = -nx;
        nz = -nz;
      }
      final samples = math.max(1, (len / spacing).floor());
      for (var s = 0; s < samples; s++) {
        final f = (s + 0.5) / samples;
        final px = ax + ex * f, py = ay + (by - ay) * f, pz = az + ez * f;
        dir.setValues(nx, 0, nz);
        bool solidAt(double h) {
          origin.setValues(px, py - h, pz); // +Y is down
          return rays.raycast(origin, dir, maxDistance: reach) != null;
        }

        final low = solidAt(crouch);
        if (!low) continue;
        final high = solidAt(stand);
        out.add(NavCoverPoint(Vector3(px, py, pz), Vector3(nx, 0, nz), !high));
      }
    }
    return out;
  }
}
