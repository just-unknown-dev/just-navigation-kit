import 'dart:typed_data';

import 'package:just_game_engine/just_game_engine.dart';
import 'package:just_game_engine/just_game_engine_3d.dart';

import 'navigation_components.dart';
import 'navmesh_geometry.dart';

/// Draws a [NavMesh3DComponent]'s navmesh while its `showNavMesh` is on: its
/// triangles a few centimetres over the ground, see-through and unlit,
/// ground in teal, marked areas in coral, built again whenever the navmesh
/// changes (a load, a bake, an obstacle's tiles).
final class NavMeshRenderProvider extends RenderProvider<NavMesh3DComponent> {
  NavMeshRenderProvider();

  /// How far above the ground it is drawn.
  static const double lift = 0.04;

  @override
  Object? revisionOf(NavMesh3DComponent mesh) =>
      (mesh.showNavMesh, mesh.debugRevision, mesh.showCoverPoints, mesh.coverRevision);

  @override
  void build(RenderProviderContext context, Entity entity, NavMesh3DComponent mesh, RenderProviderOutput out) {
    // world space, drawn relative to the entity: its transform undone
    final t = entity.getComponent<TransformComponent>();
    final toLocal = Matrix4.identity();
    t?.localToWorldInto(toLocal);
    toLocal.invert();
    if (mesh.showCoverPoints) _cover(context, mesh, toLocal, out);
    final tris = mesh.debugTriangles, areas = mesh.debugAreas;
    if (!mesh.showNavMesh || tris == null || areas == null) return;
    final count = tris.length ~/ 9;
    if (count == 0) return;

    for (final ground in [true, false]) {
      final keep = <int>[for (var i = 0; i < count; i++) if ((areas[i] == NavAreas.ground) == ground) i];
      if (keep.isEmpty) continue;
      final positions = Float32List(keep.length * 9);
      final normals = Float32List(keep.length * 9);
      final uvs = Float32List(keep.length * 6);
      final indices = Uint32List(keep.length * 3);
      var k = 0;
      for (final i in keep) {
        for (var v = 0; v < 3; v++) {
          final (x, y, z) = NavSpace.toEngine(tris[i * 9 + v * 3], tris[i * 9 + v * 3 + 1] + lift, tris[i * 9 + v * 3 + 2], mesh.debugOrigin);
          positions[k * 9 + v * 3] = x;
          positions[k * 9 + v * 3 + 1] = y;
          positions[k * 9 + v * 3 + 2] = z;
          normals[k * 9 + v * 3 + 1] = -1; // +Y is down
          indices[k * 3 + v] = k * 3 + v;
        }
        k++;
      }
      final primitive = context.uploader.uploadPrimitive(
        Shape3DMesh(positions: positions, normals: normals, uvs: uvs, indices: indices).toPrimitive(),
      );
      final material = context.uploader.material(
        Material3DData(
          baseColor: ground ? (0.10, 0.75, 0.70, 0.38) : (0.96, 0.45, 0.43, 0.5),
          metallic: 0,
          roughness: 1,
          alphaMode: AlphaMode.blend,
          doubleSided: true,
          unlit: true,
        ),
      );
      out.addMesh(primitive, material, local: toLocal, castShadows: false);
    }
  }

  /// A post at each cover point: as tall as the cover (low or high), two
  /// crossed quads.
  void _cover(RenderProviderContext context, NavMesh3DComponent mesh, Matrix4 toLocal, RenderProviderOutput out) {
    final d = mesh.debugCover;
    if (d == null || d.isEmpty) return;
    for (final low in [true, false]) {
      final at = <int>[for (var i = 0; i + 3 < d.length; i += 4) if ((d[i + 3] == 1) == low) i];
      if (at.isEmpty) continue;
      final h = low ? 0.9 : 1.6;
      const w = 0.09;
      final positions = Float32List(at.length * 8 * 3);
      final normals = Float32List(at.length * 8 * 3);
      final uvs = Float32List(at.length * 8 * 2);
      final indices = Uint32List(at.length * 12);
      var v = 0, k = 0;
      for (final i in at) {
        final x = d[i], y = d[i + 1], z = d[i + 2];
        for (final (dx, dz) in [(w, 0.0), (0.0, w)]) {
          final base = v;
          for (final (sx, sy) in [(-1.0, 0.0), (1.0, 0.0), (1.0, -h), (-1.0, -h)]) {
            positions[v * 3] = x + dx * sx;
            positions[v * 3 + 1] = y + sy; // +Y is down: up is -h
            positions[v * 3 + 2] = z + dz * sx;
            normals[v * 3 + (dx == 0 ? 0 : 2)] = 1;
            v++;
          }
          for (final j in [0, 1, 2, 0, 2, 3]) {
            indices[k++] = base + j;
          }
        }
      }
      final primitive = context.uploader.uploadPrimitive(
        Shape3DMesh(positions: positions, normals: normals, uvs: uvs, indices: indices).toPrimitive(),
      );
      final material = context.uploader.material(
        Material3DData(
          baseColor: low ? (1.0, 0.75, 0.2, 0.9) : (0.96, 0.45, 0.43, 0.9),
          metallic: 0,
          roughness: 1,
          alphaMode: AlphaMode.blend,
          doubleSided: true,
          unlit: true,
        ),
      );
      out.addMesh(primitive, material, local: toLocal, castShadows: false);
    }
  }
}
