import 'dart:math' as math;

import 'package:just_game_engine/just_game_engine.dart';
import 'package:just_game_engine/just_game_engine_3d.dart';

import 'cover_points.dart';
import 'navigation_system.dart';

/// Who hides where: picks the best cover from a threat for an agent, and
/// keeps it for that agent until it leaves. `navigation.covers`.
///
/// ```dart
/// final cover = navigation.covers.pick(guard, hero.position);
/// if (cover != null) {
///   navigation.covers.claim(guard, cover);
///   agent.setDestination(cover.position);
/// }
/// ```
class NavCovers {
  /// The cover of [nav]'s navmesh.
  NavCovers(this.nav);

  /// Whose cover points it picks among.
  final NavigationSystem nav;

  final Map<Entity, NavCoverPoint> _held = {};
  final List<(NavCoverPoint, double)> _best = [];
  final List<bool> _partial = [];
  final Vector3 _eye = Vector3.zero(), _chest = Vector3.zero();

  /// How high an agent looks from, and how high what it looks at is hit.
  double eyeHeight = 1.6, chestHeight = 1.3;

  /// The cover [agent] holds, null for none.
  NavCoverPoint? of(Entity agent) => _held[agent];

  /// How many agents hold one.
  int get held => _held.length;

  /// Has [agent] hold [cover], and let go of what it held.
  void claim(Entity agent, NavCoverPoint cover) {
    if (identical(_held[agent], cover)) return;
    leave(agent);
    _held[agent] = cover..takenBy = agent;
  }

  /// Has [agent] let go of its cover.
  void leave(Entity agent) {
    final cover = _held.remove(agent);
    if (cover != null && identical(cover.takenBy, agent)) cover.takenBy = null;
  }

  /// Whether [agent] stands at cover ([within] of it) that hides it from
  /// [threat].
  bool hides(
    Entity agent,
    Vector3 threat, {
    double maxAngle = 1.3,
    double within = 1,
  }) {
    final cover = _held[agent];
    final at = agent.getComponent<TransformComponent>()?.position;
    if (cover == null || at == null) return false;
    return _flat(at, cover.position) < within &&
        cover.facesAway(threat, maxAngle: maxAngle);
  }

  /// The best cover for [agent] from [threat] (on the ground): one that
  /// hides it from there, [nearest] to [furthest] from the threat and about
  /// [range] if there is a choice, within [reach] of the agent, not
  /// another's nor right beside one, that it can shoot from and walk to.
  /// With [flank], only round to the threat's side. Null when there is
  /// none.
  NavCoverPoint? pick(
    Entity agent,
    Vector3 threat, {
    double reach = 20,
    double nearest = 7,
    double furthest = 40,
    double range = 18,
    bool flank = false,
  }) {
    final at = agent.getComponent<TransformComponent>()?.position;
    if (at == null) return null;
    _best.clear();
    final mx = at.x - threat.x, mz = at.z - threat.z;
    final ml = math.sqrt(mx * mx + mz * mz);
    for (final c in nav.coverPoints) {
      if (c.takenBy != null && !identical(c.takenBy, agent)) continue;
      final p = c.position;
      final far = _flat(p, at);
      if (far > reach || (p.y - at.y).abs() > 5) continue;
      final hx = threat.x - p.x, hz = threat.z - p.z;
      final off = math.sqrt(hx * hx + hz * hz);
      if (off < nearest || off > furthest || !c.facesAway(threat)) continue;
      final beside = _nearestHeld(p, agent);
      if (beside < 1.2) continue;
      var score = -far - (off - range).abs() * 0.4 + (c.low ? 0 : 2.5);
      if (beside < 3) score -= 6;
      if (flank) {
        // Round the threat from where it is now: the wider the better.
        final along = ml < 1e-3 ? 1.0 : (-hx * mx - hz * mz) / (off * ml);
        if (along > 0.7) continue;
        score += (1 - along) * 8;
      }
      _keep(c, score);
    }
    for (final (c, _) in _best) {
      if (peek(agent, c, threat) == null) continue;
      _partial.clear();
      final path = nav.findPath(at, c.position, partial: _partial);
      if (path.isNotEmpty && !_partial.single) return c;
    }
    return null;
  }

  /// The best few, best first: looking and finding a way cost more than
  /// choosing.
  void _keep(NavCoverPoint c, double score) {
    if (_best.length >= 6 && score <= _best.last.$2) return;
    var i = _best.length;
    while (i > 0 && _best[i - 1].$2 < score) {
      i--;
    }
    _best.insert(i, (c, score));
    if (_best.length > 6) _best.removeLast();
  }

  /// Where [agent] sees [threat] (on the ground) from [cover]: there itself
  /// over low cover, a step to one side of high cover. Null when it does
  /// from neither side.
  Vector3? peek(Entity agent, NavCoverPoint cover, Vector3 threat) {
    _chest.setValues(threat.x, threat.y - chestHeight, threat.z);
    if (cover.low) {
      return _sees(agent, cover.position) ? Vector3.copy(cover.position) : null;
    }
    final n = cover.toWall;
    // The side the threat is on first: the shorter step into its sight.
    final p = cover.position;
    final to = -(threat.x - p.x) * n.z + (threat.z - p.z) * n.x;
    for (final side in to >= 0 ? const [1.0, -1.0] : const [-1.0, 1.0]) {
      final step = Vector3(
        p.x - n.z * side - n.x * 0.15,
        p.y,
        p.z + n.x * side - n.z * 0.15,
      );
      if (nav.walkable(p, step) && _sees(agent, step)) return step;
    }
    return null;
  }

  bool _sees(Entity agent, Vector3 from) {
    _eye.setValues(from.x, from.y - eyeHeight, from.z);
    final world = nav.world;
    final met = world.context.physics3DAccess?.firstBetween(
      world,
      _eye,
      _chest,
      ignore: agent,
    );
    // Someone near the threat is what is looked for.
    final at = met?.getComponent<TransformComponent>()?.position;
    return met == null ||
        met.hasComponent<CharacterBody3DComponent>() &&
            _flat(at!, _chest) < 1.5;
  }

  double _nearestHeld(Vector3 p, Entity but) {
    var best = double.infinity;
    for (final MapEntry(:key, :value) in _held.entries) {
      if (identical(key, but)) continue;
      best = math.min(best, _flat(value.position, p));
    }
    return best;
  }

  static double _flat(Vector3 a, Vector3 b) {
    final dx = a.x - b.x, dz = a.z - b.z;
    return math.sqrt(dx * dx + dz * dz);
  }

  /// The cover was found again: each agent holds the point where its own
  /// was, or none when that is no cover any more.
  void onFound(List<NavCoverPoint> points) {
    if (_held.isEmpty) return;
    for (final agent in _held.keys.toList()) {
      final had = _held.remove(agent)!;
      if (!agent.isAlive) continue;
      NavCoverPoint? now;
      var near = 0.8;
      for (final c in points) {
        final d = _flat(c.position, had.position);
        if (d >= near || (c.position.y - had.position.y).abs() > 1) continue;
        near = d;
        now = c;
      }
      if (now != null) _held[agent] = now..takenBy = agent;
    }
  }

  /// Lets go for agents that are gone.
  void dropGone() {
    if (_held.isEmpty) return;
    _held.removeWhere((agent, cover) {
      if (agent.isAlive) return false;
      if (identical(cover.takenBy, agent)) cover.takenBy = null;
      return true;
    });
  }

  /// The world moved back by [by].
  void shiftOrigin(Vector3 by) {
    for (final cover in _held.values) {
      cover.position.sub(by);
    }
  }
}
