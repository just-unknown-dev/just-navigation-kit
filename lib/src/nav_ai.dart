import 'dart:math' as math;

import 'package:just_game_engine/just_game_engine.dart';

import 'navigation_components.dart';
import 'navigation_system.dart';

final class _Way {
  double within = 0.5, stuck = 0;
  AiMoveState state = AiMoveState.idle;
}

/// Has behaviour trees walk the navmesh: moves every AI character with a
/// [NavAgent3DComponent] in a world with a [NavigationSystem]. The system
/// adds it.
class NavMover extends AiMover {
  final Expando<NavigationSystem> _systems = Expando();
  final Expando<_Way> _ways = Expando();

  /// The one of [context], made the first time.
  static NavMover of(EngineContext context) =>
      context.slot(NavMover, NavMover.new);

  /// The navigation of [world]; null without one.
  NavigationSystem? navigationOf(World world) => _systems[world];

  /// Has [world]'s agents walk by [system]; null for not at all.
  void attach(World world, NavigationSystem? system) {
    _systems[world] = system;
    final movers = world.context.ai.movers;
    if (!movers.contains(this)) movers.add(this);
  }

  @override
  bool moves(World world, Entity entity) =>
      entity.hasComponent<NavAgent3DComponent>() && _systems[world] != null;

  @override
  void moveTo(
    World world,
    Entity entity,
    Vector3 to, {
    double? speed,
    double within = 0.5,
  }) {
    final agent = entity.getComponent<NavAgent3DComponent>()!
      ..pace = speed
      ..setDestination(to);
    (_ways[entity] ??= _Way())
      ..within = math.max(within, agent.stoppingDistance)
      ..stuck = 0
      ..state = AiMoveState.moving;
  }

  @override
  void stop(World world, Entity entity) {
    entity.getComponent<NavAgent3DComponent>()
      ?..pace = null
      ..stop();
    _ways[entity]?.state = AiMoveState.idle;
  }

  @override
  AiMoveState stateOf(World world, Entity entity) =>
      _ways[entity]?.state ?? AiMoveState.idle;

  @override
  Vector3? randomPlace(
    World world,
    Vector3 centre,
    double radius,
    math.Random random,
  ) => _systems[world]?.randomPoint(
    centre,
    radius,
    seed: 1 + random.nextInt(1 << 30),
  );

  // The agent itself turns, in the navigation's step.
  @override
  void face(World world, Entity entity, Vector3 to, {double speed = 6}) =>
      entity.getComponent<NavAgent3DComponent>()?.face(to, speed: speed);

  @override
  void stopFacing(World world, Entity entity) {
    super.stopFacing(world, entity);
    entity.getComponent<NavAgent3DComponent>()?.stopFacing();
  }

  @override
  bool isFacing(Entity entity) =>
      entity.getComponent<NavAgent3DComponent>()?.facingPlace != null;

  @override
  void directionOf(World world, Entity entity, Vector3 out) {
    super.directionOf(world, entity, out);
    final agent = entity.getComponent<NavAgent3DComponent>();
    // Its model's front is not where the engine's characters have theirs.
    final off = math.pi - (agent?.facingOffset ?? math.pi);
    if (off.abs() < 1e-6) return;
    final c = math.cos(off), s = math.sin(off);
    out.setValues(out.x * c + out.z * s, 0, out.z * c - out.x * s);
  }

  @override
  void step(World world, Entity entity, double deltaTime) {
    super.step(world, entity, deltaTime);
    final way = _ways[entity];
    if (way == null || way.state != AiMoveState.moving) return;
    final agent = entity.getComponent<NavAgent3DComponent>();
    // Not asked yet for where it goes now.
    if (agent == null ||
        agent.index < 0 ||
        agent.appliedVersion != agent.destinationVersion) {
      return;
    }
    if (agent.pathFailed) {
      way.state = AiMoveState.blocked;
    } else if (agent.hasPath && agent.remainingDistance <= way.within) {
      way.state = AiMoveState.arrived;
    } else if (agent.velocity.length < 0.1) {
      // As near as there is a way, or held up.
      way.stuck += deltaTime;
      if (way.stuck > 2) way.state = AiMoveState.blocked;
    } else {
      way.stuck = 0;
    }
  }
}

/// Finds cover from a place or an entity on the blackboard, holds it for its
/// character (`navigation.covers`) and puts where it is on the blackboard;
/// fails when there is none.
class FindCover extends BtTask {
  /// Finds cover from what [from] names and puts it in [into].
  FindCover({
    this.from = 'targetAt',
    this.into = 'cover',
    this.reach = 20,
    this.range = 18,
    this.flank = false,
  });

  /// The threat's name.
  final String from;

  /// The name the place gets.
  final String into;

  /// How far off cover may be.
  final double reach;

  /// How far from the threat it had best be.
  final double range;

  /// Whether to look for cover to the threat's side only.
  final bool flank;

  @override
  BtStatus tick(BtRun run) {
    final covers = NavMover.of(
      run.world.context,
    ).navigationOf(run.world)?.covers;
    final threat = run.blackboard.place(from);
    if (covers == null || threat == null) return BtStatus.failure;
    final cover = covers.pick(
      run.entity,
      threat,
      reach: reach,
      range: range,
      nearest: math.min(7, range / 2),
      flank: flank,
    );
    if (cover == null) return BtStatus.failure;
    covers.claim(run.entity, cover);
    run.blackboard[into] = cover.position;
    return BtStatus.success;
  }
}

/// Finds where its character sees a threat from the cover it holds, and puts
/// that on the blackboard; fails when it does from nowhere.
class FindPeek extends BtTask {
  /// Finds where [at] is seen from and puts it in [into].
  FindPeek({this.at = 'targetAt', this.into = 'peek'});

  /// The threat's name.
  final String at;

  /// The name the place gets.
  final String into;

  @override
  BtStatus tick(BtRun run) {
    final covers = NavMover.of(
      run.world.context,
    ).navigationOf(run.world)?.covers;
    final cover = covers?.of(run.entity);
    final threat = run.blackboard.place(at);
    if (cover == null || threat == null) return BtStatus.failure;
    final place = covers!.peek(run.entity, cover, threat);
    if (place == null) return BtStatus.failure;
    run.blackboard[into] = place;
    return BtStatus.success;
  }
}

/// The kinds of nodes navigation adds to behaviour trees.
void registerNavigationNodes(BtNodeTypes nodes) => nodes
  ..add(
    BtNodeType(
      'findCover',
      kind: BtKind.task,
      label: 'Find cover',
      group: 'Move',
      description:
          'Finds cover from something, keeps it for this character and puts '
          'it on the blackboard.',
      params: const [
        BtParam(
          'from',
          FieldTypes.text,
          defaultValue: 'targetAt',
          label: 'From',
          isValueName: true,
        ),
        BtParam(
          'into',
          FieldTypes.text,
          defaultValue: 'cover',
          label: 'Put it in',
          isValueName: true,
        ),
        BtParam(
          'reach',
          FieldTypes.decimal,
          defaultValue: 20,
          label: 'Look within',
          description: 'How far off it may be.',
          min: 1,
        ),
        BtParam(
          'range',
          FieldTypes.decimal,
          defaultValue: 18,
          label: 'Fight from',
          description: 'How far from the threat it had best be.',
          min: 1,
        ),
        BtParam(
          'flank',
          FieldTypes.boolean,
          defaultValue: false,
          label: 'To its side',
          description: 'Only cover that gets round the threat.',
        ),
      ],
      node: (p) => FindCover(
        from: p.text('from'),
        into: p.text('into'),
        reach: p.number('reach'),
        range: p.number('range'),
        flank: p.isOn('flank'),
      ),
    ),
  )
  ..add(
    BtNodeType(
      'findPeek',
      kind: BtKind.task,
      label: 'Find where to peek',
      group: 'Move',
      description:
          'Finds where the threat is seen from its cover: over it, or a step '
          'to a side.',
      params: const [
        BtParam(
          'at',
          FieldTypes.text,
          defaultValue: 'targetAt',
          label: 'At',
          isValueName: true,
        ),
        BtParam(
          'into',
          FieldTypes.text,
          defaultValue: 'peek',
          label: 'Put it in',
          isValueName: true,
        ),
      ],
      node: (p) => FindPeek(at: p.text('at'), into: p.text('into')),
    ),
  )
  ..task(
    'leaveCover',
    (run, _) {
      NavMover.of(
        run.world.context,
      ).navigationOf(run.world)?.covers.leave(run.entity);
      return BtStatus.success;
    },
    label: 'Leave cover',
    group: 'Move',
    description: 'Lets others have the cover it kept.',
  )
  ..condition(
    'inCover',
    (run, p) {
      final threat = run.blackboard.place(p.text('from'));
      return threat != null &&
          (NavMover.of(
                run.world.context,
              ).navigationOf(run.world)?.covers.hides(
                run.entity,
                threat,
                within: p.number('within'),
              ) ??
              false);
    },
    label: 'While in cover',
    group: 'Conditions',
    description: 'Runs the node while its cover hides it from the threat.',
    params: const [
      BtParam(
        'from',
        FieldTypes.text,
        defaultValue: 'targetAt',
        label: 'From',
        isValueName: true,
      ),
      BtParam(
        'within',
        FieldTypes.decimal,
        defaultValue: 1,
        label: 'Within',
        description: 'How near it still counts: 1.6 lets it step out to peek.',
        min: 0,
      ),
    ],
  );
