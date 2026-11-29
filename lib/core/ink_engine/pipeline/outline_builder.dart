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

/// Stateful, causal vector outline builder with per-stage cursors so settled
/// live geometry is prefix-stable and identical to the committed stroke.
///
/// Causal gates before any sample is marked settled:
/// 1. Pressure mode (`hasConstantPressure`) latches on the first
///    [kPressureLatchPoints] (`12`) deduplicated raw points (or all points if
///    fewer).
/// 2. Start taper (`taperStartDist = min(total * 0.20, baseWidth * fS)`) settles
///    once `totalLen >= max(0.35, 5 * baseWidth * fS)`.
/// 3. End taper (`taperEndDist = min(total * 0.26, baseWidth * fE)`) keeps
///    samples within `baseWidth * fE` of the current tip unsettled (plus 1 or 2
///    samples of binomial radius-smoothing lookahead).
/// 4. Normals require 2 samples of tangent + blend lookahead.
final class IncrementalStrokeOutlineBuilder {
  IncrementalStrokeOutlineBuilder(
    this.style, {
    this.stepLength = 0.9,
    this.chunkSamples = 32,
  })  : _profile = PressureMapper.profileFor(style.toolType),
        _isBrush = style.toolType == InkToolType.brushPen,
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
          smoothing: (style.smoothing +
                  PressureMapper.profileFor(style.toolType).smoothingBoost)
              .clamp(0.0, 1.0),
          stepLength: stepLength,
          minSubdivisionsPerSegment:
              style.toolType == InkToolType.brushPen ? 6 : 5,
          extraFluid: style.toolType == InkToolType.brushPen,
        );

  /// Number of deduplicated raw points observed before latching whether the
  /// input device provides varying hardware pressure or constant pressure.
  static const int kPressureLatchPoints = 12;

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

  final ToolPhysicsProfile _profile;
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
  bool _pressureLatched = false;
  bool _latchedConstantPressure = false;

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
          _latchedConstantPressure = (_latchMaxP - _latchMinP) < 0.015;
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
    if (_chunks.isEmpty) {
      return _buildFullOutline();
    }
    return _buildTailSliceOutline();
  }

  /// Builds the complete committed outline for the entire stroke.
  ///
  /// Matches the union of all [finalizedChunks] plus [tail] by construction.
  StrokeOutline finish() {
    if (_rawAddedCount == 0) return StrokeOutline.empty;
    return _buildFullOutline();
  }

  // ignore: unused_element
  _OutlineCheckpoint _saveCheckpoint() => _OutlineCheckpoint(
        ptsLen: _pts.length,
        vel0: _velocities.isNotEmpty ? _velocities[0] : 0.0,
        emaVelocity: _emaVelocity,
        pressuresLen: _pressures.length,
        simP: _simP,
        pressureLatched: _pressureLatched,
        latchedConstantPressure: _latchedConstantPressure,
        rawRadiiLen: _rawRadii.length,
        smoothRadii1Len: _smoothRadii1.length,
        smoothRadii2Len: _smoothRadii2.length,
        rawNormalsLen: _rawNormals.length,
        prevRawNormal: _prevRawNormal,
        normalsLen: _normals.length,
        settledLeftLen: _settledLeft.length,
        settledRightLen: _settledRight.length,
        sampleIdxLen: _sampleLeftIdx.length,
        ribbonCursor: _ribbonCursor,
      );

  // ignore: unused_element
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
    _pressureLatched = cp.pressureLatched;
    _latchedConstantPressure = cp.latchedConstantPressure;

    _rawRadii.length = cp.rawRadiiLen;
    _smoothRadii1.length = cp.smoothRadii1Len;
    _smoothRadii2.length = cp.smoothRadii2Len;

    _rawNormals.length = cp.rawNormalsLen;
    _prevRawNormal = cp.prevRawNormal;
    _normals.length = cp.normalsLen;

    _settledLeft.length = cp.settledLeftLen;
    _settledRight.length = cp.settledRightLen;
    _sampleLeftIdx.length = cp.sampleIdxLen;
    _sampleRightIdx.length = cp.sampleIdxLen;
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
      _emaVelocity = i == 1 ? proxyVel : (_emaVelocity * 0.78 + proxyVel * 0.22);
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
        final blended = _rawNormals[i - 1] * 0.12 +
            _rawNormals[i] * 0.76 +
            _rawNormals[i + 1] * 0.12;
        _normals.add(
          blended.lengthSquared > 1e-6 ? blended.normalized() : _rawNormals[i],
        );
      }
      if (endOfStream && _normals.length < n) {
        _normals.add(_rawNormals[n - 1]);
      }
    }

    // 3. Pressure stage (gated on causal pressure latch; resolved speculatively
    //    from observed raw points at end-of-stream when fewer than 12 raw points).
    if (!_pressureLatched) {
      if (!endOfStream) return;
      _pressureLatched = true;
      _latchedConstantPressure = (_latchMaxP - _latchMinP) < 0.015;
    }
    if (_latchedConstantPressure && style.simulatePressure) {
      const rateOfChange = 0.275;
      final sizeRef = math.max(2.0, style.baseWidth * 1.35);
      while (_pressures.length < n) {
        final i = _pressures.length;
        if (i == 0) {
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

    // 7. Advance ribbon chains (left/right offset + dedupe; start index 0 and
    //    end-of-stream tip `n - 1` are always kept).
    while (_ribbonCursor < settledLimit) {
      final i = _ribbonCursor;
      final offset = _normals[i] * finalRadii[i];
      final lPt = _pts[i].position + offset;
      final rPt = _pts[i].position - offset;
      final isTip = endOfStream && i == n - 1;

      if (i == 0 ||
          isTip ||
          _settledLeft.last.distanceSquaredTo(lPt) > _dupEpsSq) {
        _settledLeft.add(lPt);
      }
      if (i == 0 ||
          isTip ||
          _settledRight.last.distanceSquaredTo(rPt) > _dupEpsSq) {
        _settledRight.add(rPt);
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
              ? _computeStartCap(_pts[0].position, _settledRight[0])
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

  /// Builds the full stroke outline (finalized prefix + provisional suffix),
  /// matching legacy `StrokeOutlineBuilder.build` vertex-for-vertex.
  StrokeOutline _buildFullOutline() {
    if (_rawAddedCount == 1) {
      final p = _firstRawPoint!;
      final r = PressureMapper.radiusFor(pressure: p.pressure, style: style);
      return StrokeOutline(
        polygon: _circlePolygon(p.position, r, segments: 16),
        centerline: <Vec2>[p.position],
        isDot: true,
        dotCenter: p.position,
        dotRadius: r,
      );
    }

    // Collect deduplicated provisional smoothed samples after `_pts`.
    final provSmoothed = _smoother.computeProvisionalTail();
    final provPts = <StrokePoint>[];
    StrokePoint? lastPt = _pts.isEmpty ? null : _pts.last;
    for (final pt in provSmoothed) {
      if (lastPt == null ||
          pt.position.distanceSquaredTo(lastPt.position) > _dupEpsSq) {
        provPts.add(pt);
        lastPt = pt;
      }
    }

    final finalizedCount = _pts.length;
    final n = finalizedCount + provPts.length;
    if (n == 0) return StrokeOutline.empty;

    StrokePoint ptAt(int i) =>
        i < finalizedCount ? _pts[i] : provPts[i - finalizedCount];

    if (n == 1) {
      final p = ptAt(0);
      final r = PressureMapper.radiusFor(pressure: p.pressure, style: style);
      return StrokeOutline(
        polygon: _circlePolygon(p.position, r, segments: 16),
        centerline: <Vec2>[p.position],
        isDot: true,
        dotCenter: p.position,
        dotRadius: r,
      );
    }

    final centerline = <Vec2>[
      for (var i = 0; i < n; i++) ptAt(i).position,
    ];

    if (style.isHighlighter) {
      return StrokeOutline(
        polygon: const <Vec2>[],
        centerline: centerline,
        isDot: false,
      );
    }

    // Extend cumLen & velocities over provisional samples.
    final provCumLen = List<double>.filled(provPts.length, 0.0);
    final provVel = List<double>.filled(provPts.length, 0.0);
    var prevLen = finalizedCount > 0 ? _cumLen.last : 0.0;
    var emaVel = _emaVelocity;
    for (var k = 0; k < provPts.length; k++) {
      final idx = finalizedCount + k;
      if (idx == 0) {
        provCumLen[k] = 0.0;
        provVel[k] = 0.0;
        continue;
      }
      final prev = ptAt(idx - 1);
      final curr = provPts[k];
      final segLen = curr.position.distanceTo(prev.position);
      prevLen += segLen;
      provCumLen[k] = prevLen;

      final dtMicros = curr.timestampMicros - prev.timestampMicros;
      if (dtMicros > 0) {
        final instVel = (segLen / (dtMicros / 1e6)).clamp(0.0, 3500.0);
        emaVel = idx == 1 ? instVel : (emaVel * 0.76 + instVel * 0.24);
      } else {
        final proxyVel = (segLen * 120.0).clamp(0.0, 2600.0);
        emaVel = idx == 1 ? proxyVel : (emaVel * 0.78 + proxyVel * 0.22);
      }
      provVel[k] = emaVel;
    }

    double cumLenAt(int i) =>
        i < finalizedCount ? _cumLen[i] : provCumLen[i - finalizedCount];

    final vel0 = finalizedCount >= 2
        ? _velocities[0]
        : (finalizedCount == 1
            ? provVel[0]
            : (provVel.length > 1 ? provVel[1] : 0.0));

    double velAt(int i) {
      if (i == 0) return vel0;
      return i < finalizedCount ? _velocities[i] : provVel[i - finalizedCount];
    }

    final totalLen = cumLenAt(n - 1);
    if (totalLen < 0.35) {
      final p = ptAt(0);
      final r = PressureMapper.radiusFor(pressure: p.pressure, style: style);
      return StrokeOutline(
        polygon: _circlePolygon(p.position, r, segments: 16),
        centerline: <Vec2>[p.position],
        isDot: true,
        dotCenter: p.position,
        dotRadius: r,
      );
    }

    // Resolve pressure mode using causal latch (or observed raw points if < 12).
    final hasConstantPressure = _pressureLatched
        ? _latchedConstantPressure
        : ((_latchMaxP - _latchMinP) < 0.015);

    final pressures = List<double>.filled(n, 0.5);
    if (hasConstantPressure && style.simulatePressure) {
      const rateOfChange = 0.275;
      final sizeRef = math.max(2.0, style.baseWidth * 1.35);
      final reusableCount = _pressureLatched ? _pressures.length : 0;
      for (var i = 0; i < reusableCount; i++) {
        pressures[i] = _pressures[i];
      }
      var simP = reusableCount > 0 ? _simP : 0.52;
      for (var i = reusableCount; i < n; i++) {
        if (i == 0) {
          pressures[0] = simP;
        } else {
          final dist = cumLenAt(i) - cumLenAt(i - 1);
          final sp = math.min(1.0, dist / sizeRef);
          final velNorm = (velAt(i) / 1450.0).clamp(0.0, 1.0);
          final combinedSpeed = math.max(sp, velNorm * 0.85);
          final rp = (1.0 - combinedSpeed).clamp(0.12, 0.94);
          simP = (simP + (rp - simP) * (combinedSpeed * rateOfChange + 0.06))
              .clamp(0.12, 0.94);
          pressures[i] = simP;
        }
      }
    } else {
      for (var i = 0; i < n; i++) {
        pressures[i] = ptAt(i).pressure;
      }
    }

    final taperStartDist = _profile.taperStartFactor > 0
        ? math.min(totalLen * 0.20, style.baseWidth * _profile.taperStartFactor)
        : 0.0;
    final taperEndDist = _profile.taperEndFactor > 0
        ? math.min(totalLen * 0.26, style.baseWidth * _profile.taperEndFactor)
        : 0.0;

    // Radii: reuse settled rawRadii prefix when taperStartDist already saturated.
    final rawRadii = List<double>.filled(n, 0.0);
    final settledRawCount = _rawRadii.length;
    for (var i = 0; i < settledRawCount; i++) {
      rawRadii[i] = _rawRadii[i];
    }
    for (var i = settledRawCount; i < n; i++) {
      var taperFactor = 1.0;
      final cl = cumLenAt(i);
      if (taperStartDist > 0.5 && cl < taperStartDist) {
        final k = (cl / taperStartDist).clamp(0.0, 1.0);
        final ease = k * k * (3.0 - 2.0 * k);
        taperFactor = math.min(taperFactor, 0.36 + 0.64 * ease);
      }
      final distFromEnd = totalLen - cl;
      if (taperEndDist > 0.5 && distFromEnd < taperEndDist) {
        final k = (distFromEnd / taperEndDist).clamp(0.0, 1.0);
        final ease = k * k * (3.0 - 2.0 * k);
        taperFactor = math.min(taperFactor, 0.14 + 0.86 * ease);
      }

      rawRadii[i] = PressureMapper.radiusFor(
        pressure: pressures[i],
        velocity: velAt(i),
        style: style,
        taperFactor: taperFactor,
      );
    }

    // Smooth radii (1 pass; 2 passes for brushPen).
    final radii1 = List<double>.filled(n, 0.0);
    final s1Count = math.min(_smoothRadii1.length, n);
    for (var i = 0; i < s1Count; i++) {
      radii1[i] = _smoothRadii1[i];
    }
    if (s1Count == 0) radii1[0] = rawRadii[0];
    for (var i = math.max(1, s1Count); i < n - 1; i++) {
      radii1[i] =
          0.25 * rawRadii[i - 1] + 0.50 * rawRadii[i] + 0.25 * rawRadii[i + 1];
    }
    radii1[n - 1] = rawRadii[n - 1];

    List<double> radii;
    if (_isBrush) {
      final radii2 = List<double>.filled(n, 0.0);
      final s2Count = math.min(_smoothRadii2.length, n);
      for (var i = 0; i < s2Count; i++) {
        radii2[i] = _smoothRadii2[i];
      }
      if (s2Count == 0) radii2[0] = radii1[0];
      for (var i = math.max(1, s2Count); i < n - 1; i++) {
        radii2[i] =
            0.25 * radii1[i - 1] + 0.50 * radii1[i] + 0.25 * radii1[i + 1];
      }
      radii2[n - 1] = radii1[n - 1];
      radii = radii2;
    } else {
      radii = radii1;
    }

    // Normals: reuse finalized _rawNormals and _normals prefixes.
    final rawNormals = List<Vec2>.filled(n, const Vec2(0, 1));
    final rnCount = math.min(_rawNormals.length, n - 1);
    for (var i = 0; i < rnCount; i++) {
      rawNormals[i] = _rawNormals[i];
    }
    var prevNormal = rnCount > 0 ? rawNormals[rnCount - 1] : const Vec2(0, 1);
    for (var i = rnCount; i < n; i++) {
      final Vec2 tangent;
      if (i == 0) {
        tangent = (ptAt(1).position - ptAt(0).position).normalized();
      } else if (i == n - 1) {
        tangent = (ptAt(n - 1).position - ptAt(n - 2).position).normalized();
      } else {
        final tPrev = (ptAt(i).position - ptAt(i - 1).position).normalized();
        final tNext = (ptAt(i + 1).position - ptAt(i).position).normalized();
        final sum = tPrev + tNext;
        tangent = sum.lengthSquared > 1e-6 ? sum.normalized() : tNext;
      }
      var normal = tangent.perpendicular;
      if (normal.lengthSquared <= 1e-9) {
        normal = prevNormal;
      } else {
        normal = normal.normalized();
      }
      rawNormals[i] = normal;
      prevNormal = normal;
    }

    final normals = List<Vec2>.filled(n, const Vec2(0, 1));
    final normCount = math.min(_normals.length, n - 1);
    for (var i = 0; i < normCount; i++) {
      normals[i] = _normals[i];
    }
    if (normCount == 0) normals[0] = rawNormals[0];
    for (var i = math.max(1, normCount); i < n - 1; i++) {
      final blended = rawNormals[i - 1] * 0.12 +
          rawNormals[i] * 0.76 +
          rawNormals[i + 1] * 0.12;
      normals[i] =
          blended.lengthSquared > 1e-6 ? blended.normalized() : rawNormals[i];
    }
    normals[n - 1] = rawNormals[n - 1];

    // Ribbon chains: copy settled prefix directly, append unsettled suffix.
    final left = List<Vec2>.of(_settledLeft);
    final right = List<Vec2>.of(_settledRight);
    for (var i = _ribbonCursor; i < n; i++) {
      final offset = normals[i] * radii[i];
      final lPt = ptAt(i).position + offset;
      final rPt = ptAt(i).position - offset;

      if (i == 0 || i == n - 1 || left.last.distanceSquaredTo(lPt) > _dupEpsSq) {
        left.add(lPt);
      }
      if (i == 0 ||
          i == n - 1 ||
          right.last.distanceSquaredTo(rPt) > _dupEpsSq) {
        right.add(rPt);
      }
    }

    return _assembleFullPolygon(
      left: left,
      right: right,
      startCenter: ptAt(0).position,
      endCenter: ptAt(n - 1).position,
      centerline: centerline,
    );
  }

  /// O(tail) outline builder for the live tail starting 1 segment behind the
  /// last finalized chunk's on-curve cut (guaranteeing zero hairline AA gaps).
  StrokeOutline _buildTailSliceOutline() {
    final provSmoothed = _smoother.computeProvisionalTail();
    final provPts = <StrokePoint>[];
    StrokePoint? lastPt = _pts.isEmpty ? null : _pts.last;
    for (final pt in provSmoothed) {
      if (lastPt == null ||
          pt.position.distanceSquaredTo(lastPt.position) > _dupEpsSq) {
        provPts.add(pt);
        lastPt = pt;
      }
    }

    final finalizedCount = _pts.length;
    final n = finalizedCount + provPts.length;
    StrokePoint ptAt(int i) =>
        i < finalizedCount ? _pts[i] : provPts[i - finalizedCount];

    // Extend cumLen & velocities only over provisional samples (O(provisional)).
    final provCumLen = List<double>.filled(provPts.length, 0.0);
    final provVel = List<double>.filled(provPts.length, 0.0);
    var prevLen = _cumLen.last;
    var emaVel = _emaVelocity;
    for (var k = 0; k < provPts.length; k++) {
      final idx = finalizedCount + k;
      final prev = ptAt(idx - 1);
      final curr = provPts[k];
      final segLen = curr.position.distanceTo(prev.position);
      prevLen += segLen;
      provCumLen[k] = prevLen;

      final dtMicros = curr.timestampMicros - prev.timestampMicros;
      if (dtMicros > 0) {
        final instVel = (segLen / (dtMicros / 1e6)).clamp(0.0, 3500.0);
        emaVel = emaVel * 0.76 + instVel * 0.24;
      } else {
        final proxyVel = (segLen * 120.0).clamp(0.0, 2600.0);
        emaVel = emaVel * 0.78 + proxyVel * 0.22;
      }
      provVel[k] = emaVel;
    }

    double cumLenAt(int i) =>
        i < finalizedCount ? _cumLen[i] : provCumLen[i - finalizedCount];
    double velAt(int i) =>
        i < finalizedCount ? _velocities[i] : provVel[i - finalizedCount];

    // Extend pressures over provisional samples (already latched!).
    final provPressures = List<double>.filled(provPts.length, 0.5);
    if (_latchedConstantPressure && style.simulatePressure) {
      const rateOfChange = 0.275;
      final sizeRef = math.max(2.0, style.baseWidth * 1.35);
      var simP = _simP;
      for (var k = 0; k < provPts.length; k++) {
        final idx = finalizedCount + k;
        final dist = cumLenAt(idx) - cumLenAt(idx - 1);
        final sp = math.min(1.0, dist / sizeRef);
        final velNorm = (velAt(idx) / 1450.0).clamp(0.0, 1.0);
        final combinedSpeed = math.max(sp, velNorm * 0.85);
        final rp = (1.0 - combinedSpeed).clamp(0.12, 0.94);
        simP = (simP + (rp - simP) * (combinedSpeed * rateOfChange + 0.06))
            .clamp(0.12, 0.94);
        provPressures[k] = simP;
      }
    } else {
      for (var k = 0; k < provPts.length; k++) {
        provPressures[k] = provPts[k].pressure;
      }
    }

    double pressureAt(int i) =>
        i < finalizedCount ? _pressures[i] : provPressures[i - finalizedCount];

    final totalLen = cumLenAt(n - 1);
    final taperStartDist = _maxTaperStartDist;
    final taperEndDist = _profile.taperEndFactor > 0
        ? math.min(totalLen * 0.26, _maxTaperEndDist)
        : 0.0;

    // Only compute radii & normals from `workStart` (just before _ribbonCursor)
    // to `n - 1` so per-frame cost is strictly O(tail).
    final workStart = math.max(0, _ribbonCursor - 3);
    final tailCount = n - workStart;

    final rawRadii = List<double>.filled(tailCount, 0.0);
    for (var j = 0; j < tailCount; j++) {
      final i = workStart + j;
      if (i < _rawRadii.length) {
        rawRadii[j] = _rawRadii[i];
      } else {
        var taperFactor = 1.0;
        final cl = cumLenAt(i);
        if (taperStartDist > 0.5 && cl < taperStartDist) {
          final k = (cl / taperStartDist).clamp(0.0, 1.0);
          final ease = k * k * (3.0 - 2.0 * k);
          taperFactor = math.min(taperFactor, 0.36 + 0.64 * ease);
        }
        final distFromEnd = totalLen - cl;
        if (taperEndDist > 0.5 && distFromEnd < taperEndDist) {
          final k = (distFromEnd / taperEndDist).clamp(0.0, 1.0);
          final ease = k * k * (3.0 - 2.0 * k);
          taperFactor = math.min(taperFactor, 0.14 + 0.86 * ease);
        }
        rawRadii[j] = PressureMapper.radiusFor(
          pressure: pressureAt(i),
          velocity: velAt(i),
          style: style,
          taperFactor: taperFactor,
        );
      }
    }

    final radii1 = List<double>.filled(tailCount, 0.0);
    for (var j = 0; j < tailCount; j++) {
      final i = workStart + j;
      if (i < _smoothRadii1.length) {
        radii1[j] = _smoothRadii1[i];
      } else if (i == n - 1 || j == 0 || j == tailCount - 1) {
        radii1[j] = rawRadii[j];
      } else {
        radii1[j] =
            0.25 * rawRadii[j - 1] + 0.50 * rawRadii[j] + 0.25 * rawRadii[j + 1];
      }
    }

    List<double> radii;
    if (_isBrush) {
      final radii2 = List<double>.filled(tailCount, 0.0);
      for (var j = 0; j < tailCount; j++) {
        final i = workStart + j;
        if (i < _smoothRadii2.length) {
          radii2[j] = _smoothRadii2[i];
        } else if (i == n - 1 || j == 0 || j == tailCount - 1) {
          radii2[j] = radii1[j];
        } else {
          radii2[j] =
              0.25 * radii1[j - 1] + 0.50 * radii1[j] + 0.25 * radii1[j + 1];
        }
      }
      radii = radii2;
    } else {
      radii = radii1;
    }

    final rawNormals = List<Vec2>.filled(tailCount, const Vec2(0, 1));
    var prevNormal =
        workStart > 0 ? _rawNormals[workStart - 1] : const Vec2(0, 1);
    for (var j = 0; j < tailCount; j++) {
      final i = workStart + j;
      if (i < _rawNormals.length) {
        rawNormals[j] = _rawNormals[i];
        prevNormal = rawNormals[j];
      } else {
        final Vec2 tangent;
        if (i == n - 1) {
          tangent = (ptAt(n - 1).position - ptAt(n - 2).position).normalized();
        } else {
          final tPrev = (ptAt(i).position - ptAt(i - 1).position).normalized();
          final tNext = (ptAt(i + 1).position - ptAt(i).position).normalized();
          final sum = tPrev + tNext;
          tangent = sum.lengthSquared > 1e-6 ? sum.normalized() : tNext;
        }
        var normal = tangent.perpendicular;
        if (normal.lengthSquared <= 1e-9) {
          normal = prevNormal;
        } else {
          normal = normal.normalized();
        }
        rawNormals[j] = normal;
        prevNormal = normal;
      }
    }

    final normals = List<Vec2>.filled(tailCount, const Vec2(0, 1));
    for (var j = 0; j < tailCount; j++) {
      final i = workStart + j;
      if (i < _normals.length) {
        normals[j] = _normals[i];
      } else if (i == n - 1 || j == 0 || j == tailCount - 1) {
        normals[j] = rawNormals[j];
      } else {
        final blended = rawNormals[j - 1] * 0.12 +
            rawNormals[j] * 0.76 +
            rawNormals[j + 1] * 0.12;
        normals[j] = blended.lengthSquared > 1e-6
            ? blended.normalized()
            : rawNormals[j];
      }
    }

    // Start tail 1 segment behind the chunk cut (`_chunkFromLeftIdx - 2` /
    // `_chunkFromRightIdx - 2`) so the overlap hides the seam cleanly without
    // leaving a hairline AA crack.
    final lOverlapStart = math.max(0, _chunkFromLeftIdx - 2);
    final rOverlapStart = math.max(0, _chunkFromRightIdx - 2);
    final left = _settledLeft.sublist(lOverlapStart);
    final right = _settledRight.sublist(rOverlapStart);

    for (var i = _ribbonCursor; i < n; i++) {
      final j = i - workStart;
      final offset = normals[j] * radii[j];
      final lPt = ptAt(i).position + offset;
      final rPt = ptAt(i).position - offset;

      if (i == n - 1 || left.last.distanceSquaredTo(lPt) > _dupEpsSq) {
        left.add(lPt);
      }
      if (i == n - 1 || right.last.distanceSquaredTo(rPt) > _dupEpsSq) {
        right.add(rPt);
      }
    }

    // Assemble closed tail polygon: left forward -> rounded end cap -> right
    // reversed -> closed straight across the interior back edge (hidden inside
    // the last baked chunk).
    final polygon = <Vec2>[...left];
    final endCenter = ptAt(n - 1).position;
    final endStartVec = left.last - endCenter;
    final endRadius = endStartVec.length;
    if (endRadius > 0.12) {
      final startAngle = math.atan2(endStartVec.y, endStartVec.x);
      for (var k = 1; k < _capSteps; k++) {
        final angle = startAngle - math.pi * (k / _capSteps);
        polygon.add(
          Vec2(
            endCenter.x + math.cos(angle) * endRadius,
            endCenter.y + math.sin(angle) * endRadius,
          ),
        );
      }
    }
    for (var i = right.length - 1; i >= 0; i--) {
      polygon.add(right[i]);
    }

    final centerline = <Vec2>[
      for (var i = math.max(0, _chunkFromSample - 1); i < n; i++)
        ptAt(i).position,
    ];

    return StrokeOutline(
      polygon: polygon,
      centerline: centerline,
      isDot: false,
    );
  }

  static StrokeOutline _assembleFullPolygon({
    required List<Vec2> left,
    required List<Vec2> right,
    required Vec2 startCenter,
    required Vec2 endCenter,
    required List<Vec2> centerline,
  }) {
    final polygon = <Vec2>[...left];

    final endStartVec = left.last - endCenter;
    final endRadius = endStartVec.length;
    if (endRadius > 0.12) {
      final startAngle = math.atan2(endStartVec.y, endStartVec.x);
      for (var k = 1; k < _capSteps; k++) {
        final angle = startAngle - math.pi * (k / _capSteps);
        polygon.add(
          Vec2(
            endCenter.x + math.cos(angle) * endRadius,
            endCenter.y + math.sin(angle) * endRadius,
          ),
        );
      }
    }

    for (var i = right.length - 1; i >= 0; i--) {
      polygon.add(right[i]);
    }

    final startCap = _computeStartCap(startCenter, right.first);
    polygon.addAll(startCap);

    return StrokeOutline(
      polygon: polygon,
      centerline: centerline,
      isDot: false,
    );
  }

  static List<Vec2> _computeStartCap(Vec2 startCenter, Vec2 rightFirst) {
    final startVec = rightFirst - startCenter;
    final startRadius = startVec.length;
    if (startRadius <= 0.12) return const <Vec2>[];
    final startAngle = math.atan2(startVec.y, startVec.x);
    return <Vec2>[
      for (var k = 1; k < _capSteps; k++)
        Vec2(
          startCenter.x +
              math.cos(startAngle - math.pi * (k / _capSteps)) * startRadius,
          startCenter.y +
              math.sin(startAngle - math.pi * (k / _capSteps)) * startRadius,
        ),
    ];
  }

  static List<Vec2> _circlePolygon(
    Vec2 center,
    double radius, {
    int segments = 16,
  }) {
    final pts = <Vec2>[];
    for (var i = 0; i < segments; i++) {
      final angle = (2.0 * math.pi * i) / segments;
      pts.add(
        Vec2(
          center.x + math.cos(angle) * radius,
          center.y + math.sin(angle) * radius,
        ),
      );
    }
    return pts;
  }
}

/// Lightweight snapshot of append-only list lengths and mutable stage scalars
/// taken before speculative `endOfStream` evaluation and restored in `finally`.
// ignore: unused_element
final class _OutlineCheckpoint {
  const _OutlineCheckpoint({
    required this.ptsLen,
    required this.vel0,
    required this.emaVelocity,
    required this.pressuresLen,
    required this.simP,
    required this.pressureLatched,
    required this.latchedConstantPressure,
    required this.rawRadiiLen,
    required this.smoothRadii1Len,
    required this.smoothRadii2Len,
    required this.rawNormalsLen,
    required this.prevRawNormal,
    required this.normalsLen,
    required this.settledLeftLen,
    required this.settledRightLen,
    required this.sampleIdxLen,
    required this.ribbonCursor,
  });

  final int ptsLen;
  final double vel0;
  final double emaVelocity;
  final int pressuresLen;
  final double simP;
  final bool pressureLatched;
  final bool latchedConstantPressure;
  final int rawRadiiLen;
  final int smoothRadii1Len;
  final int smoothRadii2Len;
  final int rawNormalsLen;
  final Vec2 prevRawNormal;
  final int normalsLen;
  final int settledLeftLen;
  final int settledRightLen;
  final int sampleIdxLen;
  final int ribbonCursor;
}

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
