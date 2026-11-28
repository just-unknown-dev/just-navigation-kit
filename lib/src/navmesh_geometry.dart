import 'dart:math' as math;
import 'dart:typed_data';

import 'package:just_game_engine/just_game_engine.dart';
import 'package:just_game_engine/just_game_engine_3d.dart';
import 'package:just_recast/just_recast.dart';

import 'navigation_components.dart';

/// Engine space (+Y down) and Recast's (y up): a half turn about x, which
/// keeps handedness, so a face that points out still does. Recast's is in
/// true coordinates: a world position plus the world's floating origin
/// ([origin], `World.floatingOrigin.offset`), so a navmesh baked or loaded
/// once stays right however far the world shifts.
abstract final class NavSpace {
  /// Engine (x, y, z) to Recast, in a world whose origin is at [origin].
  static (double, double, double) toRecast(double x, double y, double z, [Vector3? origin]) =>
      origin == null ? (x, -y, -z) : (x + origin.x, -(y + origin.y), -(z + origin.z));

  /// Recast (x, y, z) to engine, in a world whose origin is at [origin].
  static (double, double, double) toEngine(double x, double y, double z, [Vector3? origin]) =>
      origin == null ? (x, -y, -z) : (x - origin.x, -y - origin.y, -z - origin.z);
}

/// What [NavMeshGeometry.gather] found.
class NavMeshGathered {
  NavMeshGathered(this.input, this.colliders, this.triangles, this.waiting);

  /// What to bake.
  final NavMeshInput input;

  /// Static colliders baked in, and their triangles.
  final int colliders, triangles;

  /// Mesh colliders whose model's triangles are not loaded yet.
  final int waiting;
}

/// Gathers what a navmesh is baked from: the triangles of every static
/// collider (an entity with a `Collider3DComponent` whose body is static,
/// or that has no body — not a sensor, not a character, not an agent, not a
/// [NavObstacle3DComponent]), placed as physics places them, and the
/// scene's [NavArea3DComponent] volumes and [NavLink3DComponent] links.
class NavMeshGeometry {
  NavMeshGeometry({this.models});

  /// Where mesh colliders' triangles come from (the engine's models).
  final Collider3DGeometry? models;

  /// Points a hull is built from at most; larger ones bake as their box.
  static const int maxHullPoints = 48;

  NavMeshGathered gather(World world) {
    final origin = world.floatingOrigin.offset;
    final input = NavMeshInput();
    final verts = <double>[];
    final tris = <int>[];
    var colliders = 0, waiting = 0;
    final q = Quaternion.identity();
    final cq = Quaternion.identity();
    final p = Vector3.zero();

    for (final e in world.query([Collider3DComponent, TransformComponent])) {
      if (!e.isActive) continue;
      if (e.hasComponent<CharacterBody3DComponent>() ||
          e.hasComponent<NavObstacle3DComponent>() ||
          e.hasComponent<NavAgent3DComponent>()) {
        continue;
      }
      final body = e.getComponent<RigidBody3DComponent>();
      if (body != null && (body.bodyType != Body3DType.static || body.isSensor)) continue;
      final c = e.getComponent<Collider3DComponent>()!;
      final t = e.getComponent<TransformComponent>()!;
      final es = t.scale;
      final sx = c.scale.x * es.x, sy = c.scale.y * es.y, sz = c.scale.z * es.z;
      t.rotationInto(q);
      final r = c.rotation;
      cq.setEuler(r.x, r.y, r.z);
      final ox = c.offset.x * es.x, oy = c.offset.y * es.y, oz = c.offset.z * es.z;

      // collider space (scaled) -> world (engine) -> Recast
      void put(double x, double y, double z) {
        p.setValues(x, y, z);
        cq.rotate(p);
        p.setValues(p.x + ox, p.y + oy, p.z + oz);
        q.rotate(p);
        final (rx, ry, rz) = NavSpace.toRecast(p.x + t.position.x, p.y + t.position.y, p.z + t.position.z, origin);
        verts
          ..add(rx)
          ..add(ry)
          ..add(rz);
      }

      final before = tris.length;
      final parts = _parts(e, c, sx, sy, sz);
      if (parts == null) {
        waiting++;
        continue;
      }
      for (final part in parts) {
        _emit(part, sx, sy, sz, put, verts, tris);
      }
      if (tris.length > before) colliders++;
    }
    if (tris.isNotEmpty) {
      input.addTriangles(Float32List.fromList(verts), Int32List.fromList(tris));
    }

    // Areas: a box turned about the up axis.
    for (final e in world.query([NavArea3DComponent, TransformComponent])) {
      if (!e.isActive) continue;
      final a = e.getComponent<NavArea3DComponent>()!;
      final t = e.getComponent<TransformComponent>()!;
      final yaw = _yawOf(t, q);
      final hx = a.size.x / 2 * t.scale.x.abs(), hz = a.size.z / 2 * t.scale.z.abs();
      final hy = a.size.y / 2 * t.scale.y.abs();
      final cs = math.cos(yaw), sn = math.sin(yaw);
      final outline = Float32List(12);
      var k = 0;
      for (final (dx, dz) in [(-hx, -hz), (hx, -hz), (hx, hz), (-hx, hz)]) {
        final (rx, _, rz) = NavSpace.toRecast(t.position.x + dx * cs + dz * sn, 0, t.position.z - dx * sn + dz * cs, origin);
        outline[k++] = rx;
        outline[k++] = 0;
        outline[k++] = rz;
      }
      // +Y is down: the box spans engine y ± hy, Recast -(y ± hy)
      input.addVolume(outline, -t.position.y - hy, -t.position.y + hy, a.area);
    }

    // Links: from the entity to its end.
    for (final e in world.query([NavLink3DComponent, TransformComponent])) {
      if (!e.isActive) continue;
      final l = e.getComponent<NavLink3DComponent>()!;
      final t = e.getComponent<TransformComponent>()!;
      final Vector3 to;
      final target = l.end.isEmpty ? null : world.findEntityByName(l.end);
      final tt = target?.getComponent<TransformComponent>();
      if (tt != null) {
        to = Vector3.copy(tt.position);
      } else {
        t.rotationInto(q);
        final o = Vector3.copy(l.offset);
        q.rotate(o);
        to = t.position + o;
      }
      final (ax, ay, az) = NavSpace.toRecast(t.position.x, t.position.y, t.position.z, origin);
      final (bx, by, bz) = NavSpace.toRecast(to.x, to.y, to.z, origin);
      input.addLink(
        Float32List.fromList([ax, ay, az]),
        Float32List.fromList([bx, by, bz]),
        radius: l.radius,
        bidirectional: l.bidirectional,
        area: NavAreas.ofLink(l.kind),
        id: e.id.hashCode & 0x7fffffff,
      );
    }
    return NavMeshGathered(input, colliders, tris.length ~/ 3, waiting);
  }

  /// The parts of [c]'s shape (before scaling), or null while a mesh's
  /// triangles are not loaded.
  List<SolidPart>? _parts(Entity e, Collider3DComponent c, double sx, double sy, double sz) {
    switch (c.shape) {
      case Collider3DShape.box:
        return [SolidBox(c.size.x / 2, c.size.y / 2, c.size.z / 2)];
      case Collider3DShape.sphere:
        return [SolidSphere(c.radius)];
      case Collider3DShape.capsule:
        return [SolidCapsule(math.max(0, c.height / 2 - c.radius), c.radius)];
      case Collider3DShape.cylinder:
        return [SolidCylinder(c.height / 2, c.radius)];
      case Collider3DShape.heightField:
        final n = c.heightFieldSize;
        if (n < 2 || c.heights.length < n * n) return const [];
        final half = (n - 1) * c.cellSize / 2;
        return [
          SolidHeightField(Float32List.fromList(c.heights), n, c.cellSize, x: -half, z: -half),
        ];
      case Collider3DShape.mesh || Collider3DShape.convexHull:
        final g = models?.geometryOf(c.model, c.meshName);
        if (g == null) return c.model.isEmpty ? const [] : null;
        return [SolidMesh(g.positions, g.indices)];
      case Collider3DShape.matchShape:
        for (final comp in e.components) {
          if (comp is SolidShapeSource) return (comp as SolidShapeSource).solidParts;
        }
        return const [];
    }
  }

  /// Adds [part]'s triangles (scaled by sx, sy, sz) through [put].
  void _emit(
    SolidPart part,
    double sx,
    double sy,
    double sz,
    void Function(double, double, double) put,
    List<double> verts,
    List<int> tris,
  ) {
    final ax = sx.abs(), ay = sy.abs(), az = sz.abs();
    switch (part) {
      case SolidBox(:final halfX, :final halfY, :final halfZ, :final x, :final y, :final z):
        final hx = halfX * ax, hy = halfY * ay, hz = halfZ * az;
        final cx = x * sx, cy = y * sy, cz = z * sz;
        _hull([
          for (final i in [-1.0, 1.0])
            for (final j in [-1.0, 1.0])
              for (final k in [-1.0, 1.0]) ...[cx + i * hx, cy + j * hy, cz + k * hz],
        ], put, verts, tris);
      case SolidSphere(:final radius, :final x, :final y, :final z):
        final r = radius * math.max(ax, math.max(ay, az));
        _hull(_rings(x * sx, y * sy, z * sz, r, r * 0.7, 3, 8), put, verts, tris);
      case SolidCapsule(:final halfHeight, :final radius, :final x, :final y, :final z):
        final r = radius * math.max(ax, az);
        final h = (halfHeight + radius) * ay;
        _hull(_rings(x * sx, y * sy, z * sz, r, h, 2, 10), put, verts, tris);
      case SolidCylinder(:final halfHeight, :final radius, :final x, :final y, :final z):
        _hull(_rings(x * sx, y * sy, z * sz, radius * math.max(ax, az), halfHeight * ay, 2, 12), put, verts, tris);
      case SolidHull(:final points):
        final scaled = [
          for (var i = 0; i + 2 < points.length; i += 3) ...[points[i] * sx, points[i + 1] * sy, points[i + 2] * sz],
        ];
        _hull(scaled, put, verts, tris);
      case SolidMesh(:final positions, :final indices):
        final base = verts.length ~/ 3;
        for (var i = 0; i + 2 < positions.length; i += 3) {
          put(positions[i] * sx, positions[i + 1] * sy, positions[i + 2] * sz);
        }
        final mirrored = sx * sy * sz < 0;
        for (var i = 0; i + 2 < indices.length; i += 3) {
          tris
            ..add(base + indices[i])
            ..add(base + indices[mirrored ? i + 2 : i + 1])
            ..add(base + indices[mirrored ? i + 1 : i + 2]);
        }
      case SolidHeightField(:final heights, :final sampleCount, :final cellSize, :final x, :final y, :final z):
        final n = sampleCount;
        final base = verts.length ~/ 3;
        for (var row = 0; row < n; row++) {
          for (var col = 0; col < n; col++) {
            final h = heights[row * n + col];
            final up = h >= SolidHeightField.holeHeight ? 0.0 : h;
            put((x + col * cellSize) * sx, (y - up) * sy, (z + row * cellSize) * sz);
          }
        }
        for (var row = 0; row + 1 < n; row++) {
          for (var col = 0; col + 1 < n; col++) {
            final a = row * n + col, b = a + 1, c = a + n, d = c + 1;
            if ([a, b, c, d].any((i) => heights[i] >= SolidHeightField.holeHeight)) continue;
            // faces up in Recast (checked: flipped if not)
            _upTri(verts, tris, base + a, base + c, base + b);
            _upTri(verts, tris, base + b, base + c, base + d);
          }
        }
    }
  }

  /// A triangle wound to face up in Recast space.
  static void _upTri(List<double> v, List<int> tris, int a, int b, int c) {
    final e0x = v[b * 3] - v[a * 3], e0z = v[b * 3 + 2] - v[a * 3 + 2];
    final e1x = v[c * 3] - v[a * 3], e1z = v[c * 3 + 2] - v[a * 3 + 2];
    final ny = e0z * e1x - e0x * e1z;
    tris.addAll(ny >= 0 ? [a, b, c] : [a, c, b]);
  }

  /// Points round an upright axis: [rings] rings of [sides], from -[halfY]
  /// to +[halfY].
  static List<double> _rings(double cx, double cy, double cz, double r, double halfY, int rings, int sides) {
    final out = <double>[];
    for (var i = 0; i < rings; i++) {
      final y = rings == 1 ? 0.0 : -halfY + 2 * halfY * i / (rings - 1);
      final rr = rings > 2 ? r * math.sqrt(math.max(0.0, 1 - (y / halfY) * (y / halfY))) : r;
      for (var s = 0; s < sides; s++) {
        final a = 2 * math.pi * s / sides;
        out.addAll([cx + rr * math.cos(a), cy + y, cz + rr * math.sin(a)]);
      }
    }
    if (rings > 2) out.addAll([cx, cy - halfY, cz, cx, cy + halfY, cz]);
    return out;
  }

  /// The convex hull of [points] (xyz, collider space) as outward triangles:
  /// every face whose plane has all the points on one side. Small sets
  /// only; a larger one is baked as its box.
  void _hull(List<double> points, void Function(double, double, double) put, List<double> verts, List<int> tris) {
    var n = points.length ~/ 3;
    if (n < 4) return;
    if (n > maxHullPoints) {
      var lx = double.infinity, ly = double.infinity, lz = double.infinity;
      var hx = -double.infinity, hy = -double.infinity, hz = -double.infinity;
      for (var i = 0; i < n; i++) {
        lx = math.min(lx, points[i * 3]);
        ly = math.min(ly, points[i * 3 + 1]);
        lz = math.min(lz, points[i * 3 + 2]);
        hx = math.max(hx, points[i * 3]);
        hy = math.max(hy, points[i * 3 + 1]);
        hz = math.max(hz, points[i * 3 + 2]);
      }
      points = [
        for (final x in [lx, hx])
          for (final y in [ly, hy])
            for (final z in [lz, hz]) ...[x, y, z],
      ];
      n = 8;
    }
    final base = verts.length ~/ 3;
    for (var i = 0; i < n; i++) {
      put(points[i * 3], points[i * 3 + 1], points[i * 3 + 2]);
    }
    // The faces, in Recast space (where verts now are).
    double vx(int i) => verts[(base + i) * 3];
    double vy(int i) => verts[(base + i) * 3 + 1];
    double vz(int i) => verts[(base + i) * 3 + 2];
    const eps = 1e-5;
    for (var a = 0; a < n; a++) {
      for (var b = a + 1; b < n; b++) {
        for (var c = b + 1; c < n; c++) {
          final e0x = vx(b) - vx(a), e0y = vy(b) - vy(a), e0z = vz(b) - vz(a);
          final e1x = vx(c) - vx(a), e1y = vy(c) - vy(a), e1z = vz(c) - vz(a);
          final nx = e0y * e1z - e0z * e1y, ny = e0z * e1x - e0x * e1z, nz = e0x * e1y - e0y * e1x;
          final len = math.sqrt(nx * nx + ny * ny + nz * nz);
          if (len < 1e-9) continue;
          var pos = false, neg = false;
          for (var k = 0; k < n && !(pos && neg); k++) {
            if (k == a || k == b || k == c) continue;
            final d = (nx * (vx(k) - vx(a)) + ny * (vy(k) - vy(a)) + nz * (vz(k) - vz(a))) / len;
            if (d > eps) pos = true;
            if (d < -eps) neg = true;
          }
          if (pos && neg) continue; // not a face of the hull
          // outward: the other points behind it
          tris.addAll(pos ? [base + a, base + c, base + b] : [base + a, base + b, base + c]);
        }
      }
    }
  }

  static double _yawOf(TransformComponent t, Quaternion q) {
    t.rotationInto(q);
    final f = Vector3(0, 0, 1);
    q.rotate(f);
    return math.atan2(f.x, f.z);
  }
}
