// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/core/document_model/document_model.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';
import 'package:ink_notes/features/editor/domain/page_objects.dart'
    as editor_compat;
import 'package:ink_notes/features/editor/domain/stem_shapes.dart'
    as stem_compat;

void main() {
  group('document_model PageObject JSON round-trip & edge cases', () {
    test('round-trips all 7 PageObject subtypes with full fields', () {
      final originalObjects = <PageObject>[
        const ShapePageObject(
          id: 'shape-axes',
          x: 10,
          y: 20,
          width: 240,
          height: 180,
          zIndex: 3,
          isLocked: true,
          rotationRadians: 0.45,
          shapeKind: PresetShapeKind.cartesianAxes,
          strokeColorArgb: 0xFF1D4ED8,
          strokeWidth: 3.25,
          fillColorArgb: 0x332563EB,
          colorFollowsTheme: true,
          lineStyle: StrokeLineType.dashed,
          cartesianAxesMode: CartesianAxesMode.firstQuadrant,
          cartesianTickCount: 7,
        ),
        const ShapePageObject(
          id: 'shape-vector',
          x: 15,
          y: 25,
          width: 120,
          height: 90,
          shapeKind: PresetShapeKind.vector,
          vectorStartNorm: Vec2(0.1, 0.9),
          vectorEndNorm: Vec2(0.85, 0.2),
        ),
        const ShapePageObject(
          id: 'shape-brace',
          x: 30,
          y: 40,
          width: 50,
          height: 160,
          shapeKind: PresetShapeKind.curlyBracket,
          bracketOrientation: CurlyBracketOrientation.bottom,
        ),
        const ShapePageObject(
          id: 'shape-poly',
          x: 50,
          y: 60,
          width: 200,
          height: 150,
          shapeKind: PresetShapeKind.polyline,
          polylinePoints: <Vec2>[
            Vec2(0.0, 1.0),
            Vec2(0.5, 0.0),
            Vec2(1.0, 1.0),
          ],
          polylineClosed: true,
          lineStyle: StrokeLineType.dotted,
        ),
        const TextPageObject(
          id: 'text-1',
          x: 12,
          y: 34,
          width: 300,
          height: 80,
          zIndex: 1,
          isLocked: true,
          rotationRadians: -0.25,
          text: 'Euler identity',
          fontSize: 18.5,
          isBold: true,
          isItalic: true,
          align: TextObjectAlign.center,
          colorArgb: 0xFFDC2626,
          colorFollowsTheme: false,
        ),
        const ImagePageObject(
          id: 'img-1',
          x: 5,
          y: 15,
          width: 400,
          height: 250,
          zIndex: 2,
          imageRelPath: 'notebooks/nb-1/assets/diagram.png',
          fallbackAbsPath: '/tmp/diagram.png',
        ),
        const StickyNotePageObject(
          id: 'sticky-1',
          x: 70,
          y: 80,
          width: 180,
          height: 180,
          text: 'Review proof',
          noteColor: StickyNoteColor.pink,
          fontSize: 15.0,
        ),
        const EquationPageObject(
          id: 'eq-1',
          x: 90,
          y: 110,
          width: 220,
          height: 64,
          latex: r'\int_0^\infty e^{-x^2}\,dx = \frac{\sqrt{\pi}}{2}',
          colorArgb: 0xFF0F172A,
          colorFollowsTheme: false,
          fontSizePt: 26.0,
        ),
        const TapePageObject(
          id: 'tape-1',
          x: 100,
          y: 120,
          width: 160,
          height: 36,
          colorArgb: 0xFF10B981,
          isRevealed: true,
          label: 'Hint 1',
        ),
        const InternalLinkPageObject(
          id: 'link-1',
          x: 130,
          y: 140,
          width: 175,
          height: 38,
          zIndex: 4,
          isLocked: true,
          rotationRadians: 0.1,
          targetNotebookId: 'nb-2',
          targetPageId: 'page-7',
          targetPageIndex: 6,
          label: 'Theorem 3',
          colorArgb: 0xFF7C3AED,
          targetNotebookTitle: 'Calculus II',
        ),
      ];

      final sidecar = PageSidecarData(
        objects: originalObjects,
        rotationQuarterTurns: 5, // normalized mod 4 -> 1
        isBookmarked: true,
        outlineTitle: '  Chapter 3: Integrals  ',
        isConflictCopy: true,
        conflictSourcePageIndex: 2,
      );

      final encoded = sidecar.encodeJson();
      final decoded = PageSidecarData.decodeJson(encoded);

      expect(decoded.rotationQuarterTurns, 1);
      expect(decoded.isBookmarked, isTrue);
      expect(decoded.outlineTitle, 'Chapter 3: Integrals');
      expect(decoded.hasOutlineTitle, isTrue);
      expect(decoded.isConflictCopy, isTrue);
      expect(decoded.conflictSourcePageIndex, 2);
      expect(decoded.isEmpty, isFalse);
      expect(decoded.objects.length, originalObjects.length);

      final axes = decoded.objects[0] as ShapePageObject;
      expect(axes.shapeKind, PresetShapeKind.cartesianAxes);
      expect(axes.isLocked, isTrue);
      expect(axes.rotationRadians, 0.45);
      expect(axes.fillColorArgb, 0x332563EB);
      expect(axes.fillColorValue, 0x332563EB);
      expect(axes.colorFollowsTheme, isTrue);
      expect(axes.lineStyle, StrokeLineType.dashed);
      expect(axes.cartesianAxesMode, CartesianAxesMode.firstQuadrant);
      expect(axes.cartesianTickCount, 7);

      final vec = decoded.objects[1] as ShapePageObject;
      expect(vec.vectorStartNorm, const Vec2(0.1, 0.9));
      expect(vec.vectorEndNorm, const Vec2(0.85, 0.2));

      final brace = decoded.objects[2] as ShapePageObject;
      expect(brace.bracketOrientation, CurlyBracketOrientation.bottom);

      final poly = decoded.objects[3] as ShapePageObject;
      expect(poly.polylinePoints.length, 3);
      expect(poly.polylineClosed, isTrue);
      expect(poly.lineStyle, StrokeLineType.dotted);

      final text = decoded.objects[4] as TextPageObject;
      expect(text.text, 'Euler identity');
      expect(text.isBold, isTrue);
      expect(text.isItalic, isTrue);
      expect(text.align, TextObjectAlign.center);
      expect(text.resolvedColorArgb(isDarkBackground: true), 0xFFDC2626);

      final img = decoded.objects[5] as ImagePageObject;
      expect(img.imageRelPath, 'notebooks/nb-1/assets/diagram.png');
      expect(img.fallbackAbsPath, '/tmp/diagram.png');

      final sticky = decoded.objects[6] as StickyNotePageObject;
      expect(sticky.noteColor, StickyNoteColor.pink);
      expect(sticky.fontSize, 15.0);

      final eq = decoded.objects[7] as EquationPageObject;
      expect(eq.latex, contains(r'\sqrt{\pi}'));
      expect(eq.fontSizePt, 26.0);
      expect(eq.resolvedColorArgb(isDarkBackground: true), 0xFF0F172A);

      final tape = decoded.objects[8] as TapePageObject;
      expect(tape.isRevealed, isTrue);
      expect(tape.label, 'Hint 1');

      final link = decoded.objects[9] as InternalLinkPageObject;
      expect(link.targetNotebookId, 'nb-2');
      expect(link.targetPageId, 'page-7');
      expect(link.targetPageIndex, 6);
      expect(link.targetNotebookTitle, 'Calculus II');
      expect(link.isSameNotebook('nb-2'), isTrue);
      expect(link.isSameNotebook('nb-1'), isFalse);
    });

    test('handles legacy aliases, unknown fields, and malformed inputs', () {
      expect(PageObject.fromJson(<String, Object?>{'id': 'no-type'}), isNull);
      expect(PageObject.fromJson(<String, Object?>{'type': 'text'}), isNull);
      expect(
        PageObject.fromJson(<String, Object?>{'type': 'future_v9', 'id': 'x'}),
        isNull,
      );

      // Legacy fillColorValue alias + unknown enum values + out-of-range clamps.
      final legacyShape = PageObject.fromJson(<String, Object?>{
        'type': 'shape',
        'id': 'legacy-shape',
        'shapeKind': 'unknown_kind',
        'fillColorValue': 0x44FF0000,
        'lineStyle': 'wavy',
        'axesMode': 'unknown_mode',
        'axesTicks': 99,
        'vectorStart': <Object?>[-5.0, 2.5],
        'vectorEnd': <Object?>[double.nan, 0.5],
        'bracketOrientation': 'diagonal',
        'polylinePoints': <Object?>[
          <Object?>[0.2, 0.8],
          <Object?>[0.5],
          <Object?>[null, 0.5],
          <Object?>[1.5, -0.5],
        ],
        'extraFutureField': 'ignored',
      }) as ShapePageObject;

      expect(legacyShape.shapeKind, PresetShapeKind.square);
      expect(legacyShape.fillColorArgb, 0x44FF0000);
      expect(legacyShape.lineStyle, StrokeLineType.solid);
      expect(legacyShape.cartesianAxesMode, CartesianAxesMode.fourQuadrant);
      expect(legacyShape.cartesianTickCount, 12);
      expect(legacyShape.vectorStartNorm, const Vec2(0.0, 1.0));
      expect(legacyShape.vectorEndNorm, const Vec2(0.92, 0.15));
      expect(legacyShape.bracketOrientation, CurlyBracketOrientation.left);
      expect(legacyShape.polylinePoints, const <Vec2>[
        Vec2(0.2, 0.8),
        Vec2(1.0, 0.0),
      ]);

      // Non-finite / non-positive internal_link fields fall back safely.
      final sanitizedLink = PageObject.fromJson(<String, Object?>{
        'type': 'internal_link',
        'id': 'link-bad',
        'x': double.nan,
        'y': double.infinity,
        'width': -10,
        'height': 0,
        'rotationRadians': double.negativeInfinity,
        'targetNotebookId': '   ',
        'targetPageId': '',
        'targetPageIndex': -3,
        'targetNotebookTitle': '  ',
      }) as InternalLinkPageObject;

      expect(sanitizedLink.x, 40.0);
      expect(sanitizedLink.y, 40.0);
      expect(sanitizedLink.width, 160.0);
      expect(sanitizedLink.height, 36.0);
      expect(sanitizedLink.rotationRadians, 0.0);
      expect(sanitizedLink.targetNotebookId, isNull);
      expect(sanitizedLink.targetPageId, isNull);
      expect(sanitizedLink.targetPageIndex, isNull);
      expect(sanitizedLink.targetNotebookTitle, isNull);
      expect(sanitizedLink.isSameNotebook(null), isTrue);
    });

    test(
      'PageSidecarData edge cases: non-map root, blank title, unknown objs',
      () {
        expect(PageSidecarData.empty.isEmpty, isTrue);
        expect(
          const PageSidecarData(outlineTitle: '   ').hasOutlineTitle,
          isFalse,
        );
        expect(const PageSidecarData(outlineTitle: '   ').isEmpty, isTrue);

        expect(PageSidecarData.decodeJson('[]').isEmpty, isTrue);
        expect(PageSidecarData.decodeJson('"scalar"').isEmpty, isTrue);

        final decoded = PageSidecarData.decodeJson(
          jsonEncode(<String, Object?>{
            'version': 1,
            'rotationQuarterTurns': 7,
            'outlineTitle': '   ',
            'isConflictCopy': true,
            'conflictSourcePageIndex': -4,
            'unknownFutureKey': 42,
            'objects': <Object?>[
              <String, Object?>{'type': 'unknown_obj', 'id': 'skip-me'},
              'not-a-map',
              <String, Object?>{'type': 'text', 'id': 'keep-me', 'text': 'ok'},
            ],
          }),
        );

        expect(decoded.rotationQuarterTurns, 3);
        expect(decoded.outlineTitle, isNull);
        expect(decoded.isConflictCopy, isTrue);
        expect(decoded.conflictSourcePageIndex, isNull);
        expect(decoded.objects.length, 1);
        expect(decoded.objects.single.id, 'keep-me');
      },
    );

    test('geometry, scribble targets, and compatibility barrels match', () {
      const box = TextPageObject(
        id: 'rot-box',
        x: 100,
        y: 100,
        width: 200,
        height: 100,
        rotationRadians: math.pi / 2,
      );
      expect(box.rotatedBounds.width, closeTo(100.0, 1e-6));
      expect(box.rotatedBounds.height, closeTo(200.0, 1e-6));
      expect(box.containsPoint(const Vec2(200, 150)), isTrue);
      expect(box.containsPoint(const Vec2(290, 150)), isFalse);
      expect(box.rotatedCorners().length, 4);

      for (final kind in PresetShapeKind.values) {
        final shape = ShapePageObject(
          id: 's-${kind.name}',
          x: 10,
          y: 20,
          width: 120,
          height: 80,
          shapeKind: kind,
          rotationRadians: 0.2,
          polylineClosed: true,
        );
        final target = shape.toScribbleTarget();
        expect(target.id, shape.id);
        expect(target.segments, isNotEmpty);
      }

      // Compatibility barrels expose identical runtime types.
      const editor_compat.PageObject fromEditorBarrel =
          editor_compat.TapePageObject(
            id: 't1',
            x: 0,
            y: 0,
            width: 50,
            height: 20,
          );
      expect(fromEditorBarrel, isA<TapePageObject>());

      final polyObj =
          stem_compat.StemShapesGeometry.createPolylineFromWorldPoints(
            id: 'p1',
            worldPoints: const <Vec2>[Vec2(10, 10), Vec2(60, 20), Vec2(40, 80)],
            strokeColorArgb: 0xFF000000,
            strokeWidth: 2.0,
            closed: true,
          );
      expect(polyObj, isA<ShapePageObject>());
      expect(polyObj.polylineClosed, isTrue);

      final vecObj = StemShapesGeometry.createVectorFromEndpoints(
        id: 'v1',
        start: const Vec2(20, 90),
        end: const Vec2(120, 30),
        strokeColorArgb: 0xFF000000,
        strokeWidth: 2.0,
      );
      expect(vecObj.shapeKind, PresetShapeKind.vector);
    });
  });
}
