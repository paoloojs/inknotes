// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import '../models/geometry.dart';
import '../models/stroke_point.dart';
import '../models/stroke_style.dart';
import 'pressure_mapper.dart';
import 'stroke_smoother.dart';

/// Geometric result ready for rasterization by any graphics backend (Flutter
/// Canvas, PDF vector graphics, SVG, etc.).
final class StrokeOutline {
  const StrokeOutline({
    required this.polygon,
    required this.centerline,
    required this.isDot,
    this.dotCenter,
    this.dotRadius = 0.0,
  });

  static const StrokeOutline empty = StrokeOutline(
    polygon: <Vec2>[],
    centerline: <Vec2>[],
    isDot: false,
  );

  /// Closed outline polygon vertices (left side forward, rounded end cap,
  /// right side reversed, rounded start cap) for variable-width filled strokes.
  final List<Vec2> polygon;

  /// Smoothed centerline points (used by constant-width highlighter or patterned lines).
  final List<Vec2> centerline;

  /// True when the stroke collapses to a single tap / dot.
  final bool isDot;
  final Vec2? dotCenter;
  final double dotRadius;

  bool get isEmpty => !isDot && polygon.isEmpty && centerline.isEmpty;
}

/// Immutable settled slice of a live stroke's left/right ribbon chains
/// covering sample indices `[from, to)`.
///
/// Includes 1 boundary lookahead vertex on cut edges so the renderer can split
/// the quadratic Bézier midpoint contour **on-curve** without notches or
/// rounding artifacts:
/// - When [isFirst] is `true`, [left] spans `L[0 .. lEnd + 1]`, [right] spans
///   `R[0 .. rEnd + 1]`, and [startCap] holds the rounded entry cap vertices.
/// - When [isFirst] is `false`, [left] spans `L[lStart - 1 .. lEnd + 1]`,
///   [right] spans `R[rStart - 1 .. rEnd + 1]`, and [startCap] is empty.
final class FinalizedChunk {
  const FinalizedChunk({
    required this.from,
    required this.to,
    required this.left,
    required this.right,
    required this.isFirst,
    this.startCap = const <Vec2>[],
  });

  /// Inclusive start sample index in the builder's finalized sample buffer.
  final int from;

  /// Exclusive end sample index in the builder's finalized sample buffer.
  final int to;

  /// Left ribbon chain vertices for this chunk (including cut lookahead).
  final List<Vec2> left;

  /// Right ribbon chain vertices for this chunk (including cut lookahead).
  final List<Vec2> right;

  /// True for the stroke's initial chunk (carries [startCap]).
  final bool isFirst;

  /// Rounded start cap vertices between `right[0]` and `left[0]` when [isFirst].
  final List<Vec2> startCap;
}

/// Stateful, causal vector outline builder with a single unified stage pipeline
/// (`_advance`) shared by causal streaming (`add`), live `tail()`, and committed
/// `finish()`.
///
/// Causal gates before any sample is marked settled (`endOfStream: false`):
/// 1. Pressure mode (`hasConstantPressure`) latches on the first
///    [kPressureLatchPoints] (`12`) deduplicated raw points (or all points if
///    fewer).
/// 2. Start taper (`taperStartDist = min(total * 0.20, baseWidth * fS)`) settles
///    once `totalLen >= max(0.35, 5 * baseWidth * fS)`.
/// 3. End taper (`taperEndDist = min(total * 0.26, baseWidth * fE)`) keeps
///    samples within `baseWidth * fE` of the current tip unsettled (plus 1 or 2
///    samples of binomial radius-smoothing lookahead).
/// 4. Normals require 2 samples of tangent + blend lookahead.
///
/// Both [tail] and [finish] evaluate provisional smoother samples speculatively
/// through `_advance(endOfStream: true)` and roll back all append-only buffers
/// and stage scalars in `finally`, guaranteeing zero side effects (T5).
final class IncrementalStrokeOutlineBuilder {
  IncrementalStrokeOutlineBuilder(
    this.style, {
    this.stepLength = 0.9,
    this.chunkSamples = 32,
  }) : _isBrush = style.toolType == InkToolType.brushPen,
       _supportsChunks = supports(style),
       _maxTaperStartDist =
           PressureMapper.profileFor(style.toolType).taperStartFactor > 0
           ? style.baseWidth *
                 PressureMapper.profileFor(style.toolType).taperStartFactor
           : 0.0,
       _maxTaperEndDist =
           PressureMapper.profileFor(style.toolType).taperEndFactor > 0
           ? style.baseWidth *
                 PressureMapper.profileFor(style.toolType).taperEndFactor
           : 0.0,
       _smoother = IncrementalStrokeSmoother(
         smoothing:
             (style.smoothing +
                     PressureMapper.profileFor(style.toolType).smoothingBoost)
                 .clamp(0.0, 1.0),
         stepLength: stepLength,
         minSubdivisionsPerSegment: style.toolType == InkToolType.brushPen
             ? 6
             : 5,
         extraFluid: style.toolType == InkToolType.brushPen,
       );

  /// Number of deduplicated raw points observed before latching whether the
  /// input device provides varying hardware pressure or constant pressure.
  static const int kPressureLatchPoints = 12;

  /// Smooth causal transition length (in smoothed samples) when hardware
  /// pressure begins varying after an initially constant attack.
  static const int _latePressureBlendSteps = 8;

  static const double _dupEpsSq = 1e-4;
  static const int _capSteps = 12;

  /// Only opaque solid pen strokes emit incremental chunks; translucent tools
  /// (highlighter, pencil), uniform shapes, and dashed/dotted patterns stay on
  /// the integral full-stroke path to guarantee zero alpha-overlap or
  /// dash-phase artifacts.
  static bool supports(StrokeStyle style) =>
      !style.isHighlighter &&
      !style.isPencil &&
      !style.isUniformShape &&
      style.opacity >= 0.999 &&
      style.lineType == StrokeLineType.solid;

  final StrokeStyle style;
  final double stepLength;
  final int chunkSamples;

  final bool _isBrush;
  final bool _supportsChunks;
  final double _maxTaperStartDist;
  final double _maxTaperEndDist;
  final IncrementalStrokeSmoother _smoother;

  // Raw-point tracking for causal pressure latch and single-tap fast path.
  int _rawAddedCount = 0;
  StrokePoint? _firstRawPoint;
  int _rawCleanCount = 0;
  double _latchMinP = double.infinity;
  double _latchMaxP = double.negativeInfinity;
  double _latchRefP = 0.5;
  bool _pressureLatched = false;
  bool _latchedConstantPressure = false;
  bool _hasLateHardwarePressure = false;
  int _lateBlendStep = 0;

  // Stage 1: deduplicated finalized smoothed samples + cumLen + velocities.
  final List<StrokePoint> _pts = <StrokePoint>[];
  final List<double> _cumLen = <double>[];
  final List<double> _velocities = <double>[];
  double _emaVelocity = 0.0;

  // Stage 2: latched pressures (hardware or velocity-simulated).
  final List<double> _pressures = <double>[];
  double _simP = 0.52;

  // Stage 3: taper-safe raw radii + 1/2-pass binomial smoothed radii.
  final List<double> _rawRadii = <double>[];
  final List<double> _smoothRadii1 = <double>[];
  final List<double> _smoothRadii2 = <double>[];

  // Stage 4: unit normals + 0.12/0.76/0.12 blended normals.
  final List<Vec2> _rawNormals = <Vec2>[];
  Vec2 _prevRawNormal = const Vec2(0, 1);
  final List<Vec2> _normals = <Vec2>[];

  // Stage 5: settled deduped left/right ribbon chains and sample mappings.
  final List<Vec2> _settledLeft = <Vec2>[];
  final List<Vec2> _settledRight = <Vec2>[];
  final List<int> _sampleLeftIdx = <int>[];
  final List<int> _sampleRightIdx = <int>[];
  int _ribbonCursor = 0;

  // Chunk emission state.
  final List<FinalizedChunk> _chunks = <FinalizedChunk>[];
  int _drainedChunkCount = 0;
  int _settledVersion = 0;
  int _chunkFromSample = 0;
  int _chunkFromLeftIdx = 0;
  int _chunkFromRightIdx = 0;

  /// Increments every time a new [FinalizedChunk] is emitted.
  int get settledVersion => _settledVersion;

  /// All finalized chunks emitted so far (immutable prefix).
  List<FinalizedChunk> get finalizedChunks =>
      List<FinalizedChunk>.unmodifiable(_chunks);

  /// True once at least one [FinalizedChunk] has been emitted.
  bool get hasFinalizedChunks => _chunks.isNotEmpty;

  /// Number of settled samples whose radii, normals, and ribbon offsets are
  /// permanently finalized (never change as more points arrive).
  int get settledSampleCount => _ribbonCursor;

  /// Number of finalized smoothed samples remaining after the last emitted chunk.
  int get liveTailSampleCount => math.max(0, _pts.length - _chunkFromSample);

  /// Permanently finalized left ribbon chain vertices (prefix-stable).
  List<Vec2> get settledLeftChain => List<Vec2>.unmodifiable(_settledLeft);

  /// Permanently finalized right ribbon chain vertices (prefix-stable).
  List<Vec2> get settledRightChain => List<Vec2>.unmodifiable(_settledRight);

  /// Permanently finalized sample positions up to [settledSampleCount].
  List<Vec2> get settledCenterline => <Vec2>[
    for (var i = 0; i < _ribbonCursor; i++) _pts[i].position,
  ];

  /// Appends a filtered [StrokePoint] (from `StrokeInputFilter`) and advances
  /// every causal pipeline stage whose lookahead is satisfied.
  void add(StrokePoint p) {
    _rawAddedCount++;
    _firstRawPoint ??= p;

    final accepted = _smoother.add(p);
    if (accepted) {
      _rawCleanCount++;
      if (!_pressureLatched) {
        if (p.pressure < _latchMinP) _latchMinP = p.pressure;
        if (p.pressure > _latchMaxP) _latchMaxP = p.pressure;
        if (_rawCleanCount >= kPressureLatchPoints) {
          _pressureLatched = true;
          final avgP = (_latchMinP + _latchMaxP) * 0.5;
          _latchRefP = avgP;
          _latchedConstantPressure =
              (_latchMaxP - _latchMinP) < 0.015 && (avgP - 0.5).abs() < 0.02;
        }
      }
    }

    final newlyFinalized = _smoother.takeFinalizedPoints();
    for (final pt in newlyFinalized) {
      _appendFinalizedPoint(pt);
    }

    if (!style.isHighlighter) {
      _advance(endOfStream: false);
    }
  }

  /// Returns only the newly emitted [FinalizedChunk]s since the previous call.
  List<FinalizedChunk> takeFinalizedChunks() {
    if (_drainedChunkCount >= _chunks.length) return const <FinalizedChunk>[];
    final slice = _chunks.sublist(_drainedChunkCount);
    _drainedChunkCount = _chunks.length;
    return slice;
  }

  /// Builds the provisional live tail outline from the last finalized chunk
  /// (with 1-segment overlap to prevent hairline AA cracks) through the
  /// current nib tip, including end-taper and rounded end cap.
  ///
  /// When no chunks have been emitted yet (short strokes or non-chunked
  /// styles), returns the complete provisional stroke outline.
  StrokeOutline tail() {
    if (_rawAddedCount == 0) return StrokeOutline.empty;
    return _buildSpeculativeOutline(tailSlice: _chunks.isNotEmpty);
  }

  /// Builds the complete committed outline for the entire stroke.
  ///
  /// Matches the union of all [finalizedChunks] plus [tail] by construction.
  StrokeOutline finish() {
    if (_rawAddedCount == 0) return StrokeOutline.empty;
    return _buildSpeculativeOutline(tailSlice: false);
  }

  _OutlineCheckpoint _saveCheckpoint() => (
    ptsLen: _pts.length,
    vel0: _velocities.isNotEmpty ? _velocities[0] : 0.0,
    emaVelocity: _emaVelocity,
    pressuresLen: _pressures.length,
    simP: _simP,
    latchRefP: _latchRefP,
    pressureLatched: _pressureLatched,
    latchedConstantPressure: _latchedConstantPressure,
    hasLateHardwarePressure: _hasLateHardwarePressure,
    lateBlendStep: _lateBlendStep,
    rawRadiiLen: _rawRadii.length,
    smoothRadii1Len: _smoothRadii1.length,
    smoothRadii2Len: _smoothRadii2.length,
    rawNormalsLen: _rawNormals.length,
    prevRawNormal: _prevRawNormal,
    normalsLen: _normals.length,
    settledLeftLen: _settledLeft.length,
    settledRightLen: _settledRight.length,
    ribbonCursor: _ribbonCursor,
  );

  void _restoreCheckpoint(_OutlineCheckpoint cp) {
    _pts.length = cp.ptsLen;
    _cumLen.length = cp.ptsLen;
    _velocities.length = cp.ptsLen;
    if (cp.ptsLen > 0) {
      _velocities[0] = cp.vel0;
    }
    _emaVelocity = cp.emaVelocity;

    _pressures.length = cp.pressuresLen;
    _simP = cp.simP;
    _latchRefP = cp.latchRefP;
    _pressureLatched = cp.pressureLatched;
    _latchedConstantPressure = cp.latchedConstantPressure;
    _hasLateHardwarePressure = cp.hasLateHardwarePressure;
    _lateBlendStep = cp.lateBlendStep;

    _rawRadii.length = cp.rawRadiiLen;
    _smoothRadii1.length = cp.smoothRadii1Len;
    _smoothRadii2.length = cp.smoothRadii2Len;

    _rawNormals.length = cp.rawNormalsLen;
    _prevRawNormal = cp.prevRawNormal;
    _normals.length = cp.normalsLen;

    _settledLeft.length = cp.settledLeftLen;
    _settledRight.length = cp.settledRightLen;
    _sampleLeftIdx.length = cp.ribbonCursor;
    _sampleRightIdx.length = cp.ribbonCursor;
    _ribbonCursor = cp.ribbonCursor;
  }

  void _appendFinalizedPoint(StrokePoint pt) {
    if (_pts.isEmpty) {
      _pts.add(pt);
      _cumLen.add(0.0);
      _velocities.add(0.0);
      return;
    }

    final prev = _pts.last;
    if (pt.position.distanceSquaredTo(prev.position) <= _dupEpsSq) {
      return;
    }

    final i = _pts.length;
    final segLen = pt.position.distanceTo(prev.position);
    _pts.add(pt);
    _cumLen.add(_cumLen[i - 1] + segLen);

    final dtMicros = pt.timestampMicros - prev.timestampMicros;
    if (dtMicros > 0) {
      final instVel = (segLen / (dtMicros / 1e6)).clamp(0.0, 3500.0);
      _emaVelocity = i == 1 ? instVel : (_emaVelocity * 0.76 + instVel * 0.24);
    } else {
      final proxyVel = (segLen * 120.0).clamp(0.0, 2600.0);
      _emaVelocity = i == 1
          ? proxyVel
          : (_emaVelocity * 0.78 + proxyVel * 0.22);
    }
    _velocities.add(_emaVelocity);

    if (i == 1) {
      _velocities[0] = _velocities[1];
    }
  }

  void _advance({required bool endOfStream}) {
    final n = _pts.length;
    if (n < 2) return;

    // 1. Advance rawNormals.
    // Causal mode stops at `n - 2` (interior indices need `_pts[i + 1]`).
    // End-of-stream closes `n - 1` using the final segment tangent.
    final rawNormalLimit = endOfStream ? n : n - 1;
    while (_rawNormals.length < rawNormalLimit) {
      final i = _rawNormals.length;
      final Vec2 tangent;
      if (i == 0) {
        tangent = (_pts[1].position - _pts[0].position).normalized();
      } else if (i == n - 1) {
        tangent = (_pts[n - 1].position - _pts[n - 2].position).normalized();
      } else {
        final tPrev = (_pts[i].position - _pts[i - 1].position).normalized();
        final tNext = (_pts[i + 1].position - _pts[i].position).normalized();
        final sum = tPrev + tNext;
        tangent = sum.lengthSquared > 1e-6 ? sum.normalized() : tNext;
      }
      var normal = tangent.perpendicular;
      if (normal.lengthSquared <= 1e-9) {
        normal = _prevRawNormal;
      } else {
        normal = normal.normalized();
      }
      _rawNormals.add(normal);
      _prevRawNormal = normal;
    }

    // 2. Advance blended normals (index 0 exact; interior i needs rawNormals[i + 1];
    //    end-of-stream closes endpoint `n - 1` unsmoothed).
    if (_rawNormals.isNotEmpty) {
      if (_normals.isEmpty) {
        _normals.add(_rawNormals[0]);
      }
      while (_normals.length < _rawNormals.length - 1) {
        final i = _normals.length;
        // Avoid smearing opposite-facing normals across sharp cusps/reversals
        // (e.g. top-right cusp of cursive 'a' or tight loop of 'e').
        if (_rawNormals[i - 1].dot(_rawNormals[i + 1]) <= 0.25) {
          _normals.add(_rawNormals[i]);
        } else {
          final blended =
              _rawNormals[i - 1] * 0.12 +
              _rawNormals[i] * 0.76 +
              _rawNormals[i + 1] * 0.12;
          _normals.add(
            blended.lengthSquared > 1e-6
                ? blended.normalized()
                : _rawNormals[i],
          );
        }
      }
      if (endOfStream && _normals.length < n) {
        _normals.add(_rawNormals[n - 1]);
      }
    }

    // 3. Pressure stage (gated on causal pressure latch; resolved speculatively
    //    from observed raw points at end-of-stream when fewer than 12 raw points).
    //    If real hardware pressure begins varying after an initially constant
    //    attack, transition causally and smoothly from `_simP` to `_pts[i].pressure`
    //    without retroactively mutating any already-settled prefix (preserving T1).
    if (!_pressureLatched) {
      if (!endOfStream) return;
      _pressureLatched = true;
      final avgP = (_latchMinP + _latchMaxP) * 0.5;
      _latchRefP = avgP;
      _latchedConstantPressure =
          (_latchMaxP - _latchMinP) < 0.015 && (avgP - 0.5).abs() < 0.02;
    }
    if (_latchedConstantPressure && style.simulatePressure) {
      const rateOfChange = 0.275;
      final sizeRef = math.max(2.0, style.baseWidth * 1.35);
      while (_pressures.length < n) {
        final i = _pressures.length;
        final rawP = _pts[i].pressure;
        if (!_hasLateHardwarePressure && (rawP - _latchRefP).abs() >= 0.015) {
          _hasLateHardwarePressure = true;
          _lateBlendStep = 0;
        }
        if (_hasLateHardwarePressure) {
          if (_lateBlendStep < _latePressureBlendSteps) {
            _lateBlendStep++;
            final t = _lateBlendStep / _latePressureBlendSteps;
            final smoothT = t * t * (3.0 - 2.0 * t);
            _pressures.add(_simP + (rawP - _simP) * smoothT);
          } else {
            _pressures.add(rawP);
          }
        } else if (i == 0) {
          _simP = 0.52;
          _pressures.add(_simP);
        } else {
          final dist = _cumLen[i] - _cumLen[i - 1];
          final sp = math.min(1.0, dist / sizeRef);
          final velNorm = (_velocities[i] / 1450.0).clamp(0.0, 1.0);
          final combinedSpeed = math.max(sp, velNorm * 0.85);
          final rp = (1.0 - combinedSpeed).clamp(0.12, 0.94);
          _simP = (_simP + (rp - _simP) * (combinedSpeed * rateOfChange + 0.06))
              .clamp(0.12, 0.94);
          _pressures.add(_simP);
        }
      }
    } else {
      while (_pressures.length < n) {
        _pressures.add(_pts[_pressures.length].pressure);
      }
    }

    // 4. Start-taper & dot-threshold gate (omitted at end-of-stream).
    final totalLen = _cumLen.last;
    if (!endOfStream) {
      final startGate = math.max(0.35, 5.0 * _maxTaperStartDist);
      if (totalLen < startGate) return;
    }

    final taperStartDist = endOfStream
        ? (_maxTaperStartDist > 0.0
              ? math.min(totalLen * 0.20, _maxTaperStartDist)
              : 0.0)
        : _maxTaperStartDist;
    final taperEndDist = endOfStream && _maxTaperEndDist > 0.0
        ? math.min(totalLen * 0.26, _maxTaperEndDist)
        : 0.0;

    // 5. Raw radii: causal mode stops at `_maxTaperEndDist` from the current tip;
    //    end-of-stream computes through `n - 1` including end taper.
    while (_rawRadii.length < n) {
      final i = _rawRadii.length;
      final cl = _cumLen[i];
      final distFromEnd = totalLen - cl;
      if (!endOfStream && distFromEnd < _maxTaperEndDist) break;

      var taperFactor = 1.0;
      if (taperStartDist > 0.5 && cl < taperStartDist) {
        final k = (cl / taperStartDist).clamp(0.0, 1.0);
        final ease = k * k * (3.0 - 2.0 * k);
        taperFactor = math.min(taperFactor, 0.36 + 0.64 * ease);
      }
      if (endOfStream && taperEndDist > 0.5 && distFromEnd < taperEndDist) {
        final k = (distFromEnd / taperEndDist).clamp(0.0, 1.0);
        final ease = k * k * (3.0 - 2.0 * k);
        taperFactor = math.min(taperFactor, 0.14 + 0.86 * ease);
      }

      _rawRadii.add(
        PressureMapper.radiusFor(
          pressure: _pressures[i],
          velocity: _velocities[i],
          style: style,
          taperFactor: taperFactor,
        ),
      );
    }

    // 6. Binomial radius smoothing pass 1 (and pass 2 for brushPen).
    _advanceBinomialPass(_rawRadii, _smoothRadii1, endOfStream: endOfStream);
    if (_isBrush) {
      _advanceBinomialPass(
        _smoothRadii1,
        _smoothRadii2,
        endOfStream: endOfStream,
      );
    }

    final finalRadii = _isBrush ? _smoothRadii2 : _smoothRadii1;
    final settledLimit = math.min(finalRadii.length, _normals.length);

    // 7. Advance ribbon chains (left/right offset + dedupe + inner-corner
    //    swallowtail/bowtie guard; start index 0 and end-of-stream tip `n - 1`
    //    are always kept).
    while (_ribbonCursor < settledLimit) {
      final i = _ribbonCursor;
      final offset = _normals[i] * finalRadii[i];
      final lPt = _pts[i].position + offset;
      final rPt = _pts[i].position - offset;
      final isTip = endOfStream && i == n - 1;

      if (i == 0 || isTip) {
        _settledLeft.add(lPt);
        _settledRight.add(rPt);
      } else {
        // When curvature radius R < stroke half-width r (sharp turns & cusps on
        // 'a', 'e', 'm', 'n'), the inner offset moves backward opposite to the
        // centerline segment (`delta · seg < 0`), creating a swallowtail bowtie.
        // Skipping backward-folding inner vertices keeps the inner corner pinned
        // cleanly while the outer chain sweeps a smooth rounded arc.
        final seg = _pts[i].position - _pts[i - 1].position;
        final dL = lPt - _settledLeft.last;
        if (dL.lengthSquared > _dupEpsSq && dL.dot(seg) >= 0.0) {
          _settledLeft.add(lPt);
        }
        final dR = rPt - _settledRight.last;
        if (dR.lengthSquared > _dupEpsSq && dR.dot(seg) >= 0.0) {
          _settledRight.add(rPt);
        }
      }
      _sampleLeftIdx.add(_settledLeft.length - 1);
      _sampleRightIdx.add(_settledRight.length - 1);
      _ribbonCursor++;
    }

    // 8. Emit FinalizedChunks only during causal streaming (never speculatively).
    if (!endOfStream && _supportsChunks) {
      _tryEmitChunks();
    }
  }

  static void _advanceBinomialPass(
    List<double> src,
    List<double> dst, {
    required bool endOfStream,
  }) {
    if (src.isEmpty) return;
    if (dst.isEmpty) {
      dst.add(src[0]);
    }
    while (dst.length < src.length - 1) {
      final i = dst.length;
      dst.add(0.25 * src[i - 1] + 0.50 * src[i] + 0.25 * src[i + 1]);
    }
    if (endOfStream && dst.length < src.length) {
      dst.add(src[src.length - 1]);
    }
  }

  void _tryEmitChunks() {
    final step = math.max(4, chunkSamples);
    while (_ribbonCursor - _chunkFromSample > step) {
      // Reserve at least 1 settled sample beyond `toSample` so both left and
      // right chains can supply a forward lookahead vertex for the on-curve cut.
      var toSample = _chunkFromSample + step;
      while (toSample < _ribbonCursor) {
        final lEnd = _sampleLeftIdx[toSample - 1];
        final rEnd = _sampleRightIdx[toSample - 1];
        final isFirst = _chunks.isEmpty;
        final hasMinFirst = !isFirst || (lEnd >= 2 && rEnd >= 2);
        final hasOwnVerts =
            lEnd >= _chunkFromLeftIdx && rEnd >= _chunkFromRightIdx;
        final hasForwardLookahead =
            lEnd + 1 < _settledLeft.length && rEnd + 1 < _settledRight.length;

        if (hasMinFirst && hasOwnVerts && hasForwardLookahead) {
          final leftSlice = isFirst
              ? _settledLeft.sublist(0, lEnd + 2)
              : _settledLeft.sublist(_chunkFromLeftIdx - 1, lEnd + 2);
          final rightSlice = isFirst
              ? _settledRight.sublist(0, rEnd + 2)
              : _settledRight.sublist(_chunkFromRightIdx - 1, rEnd + 2);
          final startCap = isFirst
              ? _computeCapArc(_pts[0].position, _settledRight[0])
              : const <Vec2>[];

          _chunks.add(
            FinalizedChunk(
              from: _chunkFromSample,
              to: toSample,
              left: List<Vec2>.unmodifiable(leftSlice),
              right: List<Vec2>.unmodifiable(rightSlice),
              isFirst: isFirst,
              startCap: startCap,
            ),
          );
          _chunkFromSample = toSample;
          _chunkFromLeftIdx = lEnd + 1;
          _chunkFromRightIdx = rEnd + 1;
          _settledVersion++;
          break;
        }
        toSample++;
      }
      if (toSample >= _ribbonCursor) {
        // Need more settled samples to satisfy lookahead constraints.
        break;
      }
    }
  }

  /// Speculatively appends provisional smoother samples, runs the unified
  /// `_advance(endOfStream: true)` stages, assembles either the full stroke
  /// outline (`tailSlice: false`) or the live tail slice starting 1 segment
  /// behind the last finalized chunk (`tailSlice: true`), and rolls back all
  /// speculative state in `finally`.
  StrokeOutline _buildSpeculativeOutline({required bool tailSlice}) {
    if (!tailSlice && _rawAddedCount == 1) {
      return _dotOutline(_firstRawPoint!);
    }

    final cp = _saveCheckpoint();
    try {
      final provSmoothed = _smoother.computeProvisionalTail();
      for (final pt in provSmoothed) {
        _appendFinalizedPoint(pt);
      }

      final n = _pts.length;
      if (n == 0) return StrokeOutline.empty;
      if (!tailSlice) {
        if (n == 1) return _dotOutline(_pts[0]);
        if (style.isHighlighter) {
          return StrokeOutline(
            polygon: const <Vec2>[],
            centerline: <Vec2>[for (var i = 0; i < n; i++) _pts[i].position],
            isDot: false,
          );
        }
        if (_cumLen.last < 0.35) {
          return _dotOutline(_pts[0]);
        }
      }

      _advance(endOfStream: true);

      if (tailSlice) {
        // Start tail 1 segment behind the chunk cut (`_chunkFromLeftIdx - 2` /
        // `_chunkFromRightIdx - 2`) so the overlap hides the seam cleanly
        // without leaving a hairline AA crack.
        return _assemblePolygon(
          left: _settledLeft,
          right: _settledRight,
          leftStart: math.max(0, _chunkFromLeftIdx - 2),
          rightStart: math.max(0, _chunkFromRightIdx - 2),
          endCenter: _pts.last.position,
          centerline: <Vec2>[
            for (var i = math.max(0, _chunkFromSample - 1); i < n; i++)
              _pts[i].position,
          ],
        );
      }

      return _assemblePolygon(
        left: _settledLeft,
        right: _settledRight,
        startCenter: _pts.first.position,
        endCenter: _pts.last.position,
        centerline: <Vec2>[for (var i = 0; i < n; i++) _pts[i].position],
      );
    } finally {
      _restoreCheckpoint(cp);
    }
  }

  StrokeOutline _dotOutline(StrokePoint p) {
    final r = PressureMapper.radiusFor(pressure: p.pressure, style: style);
    return StrokeOutline(
      polygon: _circlePolygon(p.position, r, segments: 16),
      centerline: <Vec2>[p.position],
      isDot: true,
      dotCenter: p.position,
      dotRadius: r,
    );
  }

  /// Assembles a closed outline polygon from `[leftStart .. left.length)`
  /// forward, a rounded end cap around [endCenter], `[rightStart .. right.length)`
  /// reversed, and an optional rounded start cap around [startCenter] (omitted
  /// for chunked tails whose back edge lies inside the last baked chunk).
  static StrokeOutline _assemblePolygon({
    required List<Vec2> left,
    required List<Vec2> right,
    required Vec2 endCenter,
    required List<Vec2> centerline,
    int leftStart = 0,
    int rightStart = 0,
    Vec2? startCenter,
  }) {
    final polygon = <Vec2>[
      for (var i = leftStart; i < left.length; i++) left[i],
    ];
    polygon.addAll(_computeCapArc(endCenter, left.last));
    for (var i = right.length - 1; i >= rightStart; i--) {
      polygon.add(right[i]);
    }
    if (startCenter != null) {
      polygon.addAll(_computeCapArc(startCenter, right[rightStart]));
    }
    return StrokeOutline(
      polygon: polygon,
      centerline: centerline,
      isDot: false,
    );
  }

  /// Computes a semicircular rounded cap arc sweeping clockwise (`-pi`) around
  /// [center] starting from [fromVertex].
  static List<Vec2> _computeCapArc(Vec2 center, Vec2 fromVertex) {
    final startVec = fromVertex - center;
    final radius = startVec.length;
    if (radius <= 0.12) return const <Vec2>[];
    final startAngle = math.atan2(startVec.y, startVec.x);
    return <Vec2>[
      for (var k = 1; k < _capSteps; k++)
        Vec2(
          center.x + math.cos(startAngle - math.pi * (k / _capSteps)) * radius,
          center.y + math.sin(startAngle - math.pi * (k / _capSteps)) * radius,
        ),
    ];
  }

  static List<Vec2> _circlePolygon(
    Vec2 center,
    double radius, {
    int segments = 16,
  }) => <Vec2>[
    for (var i = 0; i < segments; i++)
      Vec2(
        center.x + math.cos((2.0 * math.pi * i) / segments) * radius,
        center.y + math.sin((2.0 * math.pi * i) / segments) * radius,
      ),
  ];
}

/// Snapshot of append-only buffer lengths and mutable stage scalars taken
/// before speculative `endOfStream` evaluation and restored in `finally`.
typedef _OutlineCheckpoint = ({
  int ptsLen,
  double vel0,
  double emaVelocity,
  int pressuresLen,
  double simP,
  double latchRefP,
  bool pressureLatched,
  bool latchedConstantPressure,
  bool hasLateHardwarePressure,
  int lateBlendStep,
  int rawRadiiLen,
  int smoothRadii1Len,
  int smoothRadii2Len,
  int rawNormalsLen,
  Vec2 prevRawNormal,
  int normalsLen,
  int settledLeftLen,
  int settledRightLen,
  int ribbonCursor,
});

/// Builds organic, variable-width outline polygons from raw [StrokePoint]s
/// via [IncrementalStrokeOutlineBuilder]:
///
/// 1. Exact Centripetal Catmull-Rom curve subdivision (zero inward shrinking
///    on small circles and letters like `o` and `e`).
/// 2. Per-tool `perfect_freehand` thinning (`ballpoint ~0.10`, `fountain ~0.50`,
///    `brush ~0.80`, `pencil ~0.22`) + automatic velocity fallback when pressure
///    is constant across the causal latch window.
/// 3. Faithful ribbon borders (zero aggressive vertex dropping on small arcs)
///    + high-resolution rounded caps rendered with midpoint quadratic Béziers.
abstract final class StrokeOutlineBuilder {
  static StrokeOutline build(
    List<StrokePoint> rawPoints,
    StrokeStyle style, {
    double stepLength = 0.9,
  }) {
    if (rawPoints.isEmpty) return StrokeOutline.empty;
    final builder = IncrementalStrokeOutlineBuilder(
      style,
      stepLength: stepLength,
    );
    for (final p in rawPoints) {
      builder.add(p);
    }
    return builder.finish();
  }
}
