// The NavMesh's card in the editor's inspector: its Bake button and what is
// loaded are inside the card, under its fields (not a section of their own
// after every component), with a Bake button in the card's header too.
// Saves build/navmesh_inspector.png to look at.
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter_test/flutter_test.dart';
import 'package:just_editor_core/host.dart';
import 'package:just_game_engine/just_game_engine.dart';
import 'package:just_navigation_kit/editor.dart';
import 'package:just_navigation_kit/just_navigation_kit.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('the NavMesh card holds its Bake button and what is loaded', (tester) async {
    // real letters in the picture (the test font draws boxes)
    final font = File('C:/Windows/Fonts/segoeui.ttf');
    if (font.existsSync()) {
      await tester.runAsync(() async {
        final loader = FontLoader('Roboto')..addFont(Future.value(ByteData.sublistView(font.readAsBytesSync())));
        await loader.load();
      });
    }
    final world = World()
      ..context.installAll([NavigationKit.extension])
      ..initialize();
    addTearDown(world.dispose);
    world.addSystem(NavigationSystem(read: (_) async => null));
    final entity = world.createEntityWithComponents([
      TransformComponent(),
      NavMesh3DComponent(navmeshPath: 'assets/navmesh/level.navmesh'),
    ], name: 'Navigation');
    final scope = EditorScope(world: world, modules: [NavigationModule()]);
    addTearDown(scope.dispose);

    await tester.binding.setSurfaceSize(const Size(400, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final key = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: Brightness.dark, fontFamily: 'Roboto'),
        home: Scaffold(
          backgroundColor: EditorTheme.panelBg,
          body: EditorScopeProvider(
            scope: scope,
            child: RepaintBoundary(
              key: key,
              child: ColoredBox(
                color: EditorTheme.panelBg,
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final s in buildComponentSections(entity: entity, sceneState: scope.sceneState, scope: scope))
                        s,
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 600));

    expect(find.text('Bake navmesh'), findsOneWidget);
    expect(find.byTooltip('Bake the navmesh'), findsOneWidget, reason: "the card's header button");
    expect(find.textContaining('Loads assets/navmesh/level.navmesh'), findsOneWidget);

    final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = (await tester.runAsync(() => boundary.toImage()))!;
    final png = (await tester.runAsync(() => image.toByteData(format: ui.ImageByteFormat.png)))!;
    File('build/navmesh_inspector.png')
      ..parent.createSync(recursive: true)
      ..writeAsBytesSync(png.buffer.asUint8List());
    // the panel ticks twice a second: stop it before the test ends
    await tester.pumpWidget(const SizedBox());
  });
}
