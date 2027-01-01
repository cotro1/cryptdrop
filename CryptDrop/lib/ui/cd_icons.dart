import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'app_theme.dart';

/// CryptDrop 自绘图标字形。全部按 24×24 网格设计，由 [CdIcon] 依据当前主题
/// 用不同笔触/装饰绘制：同一语义在不同主题里长得不一样，而不是只换颜色。
enum CdGlyph {
  send,
  receive,
  settings,
  folder,
  file,
  shield,
  verified,
  infinite,
  lan,
  qr,
  copy,
  paste,
  warning,
  stop,
  home,
  back,
  forward,
  terminal,
  scan,
  broadcast,
  link,
  play,
  save,
  rotate,
  shuffle,
  key,
  keyPsk,
  server,
  door,
  devices,
  eye,
  eyeOff,
  swap,
  verifyDoc,
  error,
  cancel,
  palette,
  translate,
  book,
  help,
  checkCircle,
  check,
  circle,
  chevron,
}

/// 主题对应的图标画法。
/// - pixel:    矩阵终端，方块笔触 + 像素偏移重影 + 角落数据块
/// - phosphor: 琥珀 CRT，荧光晕 + 圆笔触 + 高亮灯芯
/// - neon:     赛博霓虹，锐利折角 + 辉光 + 取景框角标
/// - crystal:  极地寒冰，双线细描 + 冰棱角钻点
/// - hazard:   赤红警戒，粗重描边 + 半透明填充 + 四角瞄准刻度
/// - chroma:   蒸汽波，红青色散双影 + 圆润描边
/// - hairline: 极简白噪，单线细描，无任何装饰
CdIconFlavor cdIconFlavorOf(CdIntroTheme t) {
  return switch (t.id) {
    'matrix' => CdIconFlavor.pixel,
    'amber' => CdIconFlavor.phosphor,
    'cyber' => CdIconFlavor.neon,
    'ice' => CdIconFlavor.crystal,
    'crimson' => CdIconFlavor.hazard,
    'vapor' => CdIconFlavor.chroma,
    _ => CdIconFlavor.hairline,
  };
}

enum CdIconFlavor { pixel, phosphor, neon, crystal, hazard, chroma, hairline }

// ---------------------------------------------------------------------------
// 迷你路径解析器：支持 M L H V C Q A O Z（绝对坐标；O x y r 画圆）
// ---------------------------------------------------------------------------

final RegExp _cdPathToken = RegExp(r'[MLHVCQAOZ]|-?\d*\.?\d+');
final Map<String, Path> _cdPathCache = <String, Path>{};

Path _cdPath(String d) {
  final cached = _cdPathCache[d];
  if (cached != null) return cached;
  final toks = _cdPathToken.allMatches(d).map((m) => m.group(0)!).toList();
  final p = Path();
  var i = 0;
  var cx = 0.0, cy = 0.0, sx = 0.0, sy = 0.0;
  var cmd = '';
  double n() => double.parse(toks[i++]);
  while (i < toks.length) {
    final tk = toks[i];
    final cu = tk.codeUnitAt(0);
    if (cu >= 65 && cu <= 90) {
      cmd = tk;
      i++;
      if (cmd == 'Z') {
        p.close();
        cx = sx;
        cy = sy;
        continue;
      }
    }
    if (cmd == 'M') {
      cx = n();
      cy = n();
      sx = cx;
      sy = cy;
      p.moveTo(cx, cy);
      cmd = 'L';
    } else if (cmd == 'L') {
      cx = n();
      cy = n();
      p.lineTo(cx, cy);
    } else if (cmd == 'H') {
      cx = n();
      p.lineTo(cx, cy);
    } else if (cmd == 'V') {
      cy = n();
      p.lineTo(cx, cy);
    } else if (cmd == 'C') {
      final x1 = n(), y1 = n(), x2 = n(), y2 = n(), x = n(), y = n();
      p.cubicTo(x1, y1, x2, y2, x, y);
      cx = x;
      cy = y;
    } else if (cmd == 'Q') {
      final x1 = n(), y1 = n(), x = n(), y = n();
      p.quadraticBezierTo(x1, y1, x, y);
      cx = x;
      cy = y;
    } else if (cmd == 'A') {
      final rx = n(), ry = n();
      n(); // x-axis-rotation
      final large = n() != 0;
      final sweep = n() != 0;
      final x = n(), y = n();
      p.arcToPoint(
        Offset(x, y),
        radius: Radius.elliptical(rx.abs(), ry.abs()),
        largeArc: large,
        clockwise: sweep,
      );
      cx = x;
      cy = y;
    } else if (cmd == 'O') {
      final x = n(), y = n(), r = n();
      p.addOval(Rect.fromCircle(center: Offset(x, y), radius: r));
      cx = x + r;
      cy = y;
    } else {
      i++; // 防御：未知 token 直接跳过
    }
  }
  _cdPathCache[d] = p;
  return p;
}

class _GlyphGeom {
  _GlyphGeom({required this.strokes, this.fills = const <Path>[]});
  final List<Path> strokes;
  final List<Path> fills;
}

const Map<CdGlyph, List<String>> _cdGlyphStrokes = <CdGlyph, List<String>>{
  CdGlyph.send: <String>[
    'M4.2 14.8 V18.6 Q4.2 20.4 6 20.4 H18 Q19.8 20.4 19.8 18.6 V14.8',
    'M12 15.2 V3.6',
    'M7.4 8 L12 3.4 L16.6 8',
  ],
  CdGlyph.receive: <String>[
    'M4.2 14.8 V18.6 Q4.2 20.4 6 20.4 H18 Q19.8 20.4 19.8 18.6 V14.8',
    'M12 3.6 V15.2',
    'M7.4 10.8 L12 15.4 L16.6 10.8',
  ],
  CdGlyph.settings: <String>[
    'M3.2 6.4 H12.2',
    'M17.8 6.4 H20.8',
    'O 15 6.4 2.6',
    'M3.2 12 H6.4',
    'M11.6 12 H20.8',
    'O 9 12 2.6',
    'M3.2 17.6 H12.6',
    'M18.2 17.6 H20.8',
    'O 15.4 17.6 2.6',
  ],
  CdGlyph.folder: <String>[
    'M3.2 7.4 Q3.2 5.4 5.2 5.4 H9.1 L11.2 7.8 H18.8 Q20.8 7.8 20.8 9.8 V17 Q20.8 19 18.8 19 H5.2 Q3.2 19 3.2 17 Z',
    'M3.2 10.6 H20.8',
  ],
  CdGlyph.file: <String>[
    'M6.2 3.2 H13.6 L18.8 8.4 V19 Q18.8 20.8 17 20.8 H6.2 Q4.4 20.8 4.4 19 V5 Q4.4 3.2 6.2 3.2 Z',
    'M13.6 3.2 V8.4 H18.8',
  ],
  CdGlyph.shield: <String>[
    'M12 3 L19.4 5.8 V11.4 C19.4 16 16.3 19.4 12 20.8 C7.7 19.4 4.6 16 4.6 11.4 V5.8 Z',
    'M8.6 11.9 L11 14.3 L15.4 9.6',
  ],
  CdGlyph.verified: <String>[
    'O 12 9.6 6.6',
    'M8.9 9.8 L11 11.9 L15.2 7.5',
    'M8.3 15.4 L6.8 20.8',
    'M15.7 15.4 L17.2 20.8',
  ],
  CdGlyph.infinite: <String>[
    'M6.4 7.6 C8.4 7.6 10 9.4 12 12 C14 14.6 15.6 16.4 17.6 16.4 A4.4 4.4 0 0 0 17.6 7.6 C15.6 7.6 14 9.4 12 12 C10 14.6 8.4 16.4 6.4 16.4 A4.4 4.4 0 0 1 6.4 7.6 Z',
  ],
  CdGlyph.lan: <String>[
    'O 12 5.2 2.4',
    'O 5 18.8 2.4',
    'O 19 18.8 2.4',
    'M12 7.6 V11.8',
    'M12 11.8 V13.8 H5 V16.4',
    'M12 13.8 H19 V16.4',
  ],
  CdGlyph.qr: <String>[
    'M3.6 3.6 H9.6 V9.6 H3.6 Z',
    'M14.4 3.6 H20.4 V9.6 H14.4 Z',
    'M3.6 14.4 H9.6 V20.4 H3.6 Z',
    'M16.4 16.4 H18.2 V18.2 H16.4 Z',
  ],
  CdGlyph.copy: <String>[
    'M8.4 8.6 H16.8 Q19.6 8.6 19.6 11.4 V16.8 Q19.6 19.6 16.8 19.6 H8.4 Q5.6 19.6 5.6 16.8 V11.4 Q5.6 8.6 8.4 8.6 Z',
    'M4.8 15.2 Q3.2 15.2 3.2 13.4 V6.4 Q3.2 3.6 6 3.6 H13 Q14.8 3.6 14.8 5.2',
  ],
  CdGlyph.paste: <String>[
    'M9 4.4 H7 Q4.6 4.4 4.6 6.8 V18.6 Q4.6 21 7 21 H17 Q19.4 21 19.4 18.6 V6.8 Q19.4 4.4 17 4.4 H15',
    'M9.2 3.2 H14.8 Q15.8 3.2 15.8 4.2 V5.8 Q15.8 6.8 14.8 6.8 H9.2 Q8.2 6.8 8.2 5.8 V4.2 Q8.2 3.2 9.2 3.2 Z',
    'M8.2 12 H15.8',
    'M8.2 15.6 H13',
  ],
  CdGlyph.warning: <String>[
    'M10.4 4.2 Q12 1.6 13.6 4.2 L21.1 17 Q22.6 19.6 19.7 19.6 H4.3 Q1.4 19.6 2.9 17 Z',
    'M12 8.6 V13.4',
  ],
  CdGlyph.stop: <String>[
    'M7 4.8 H17 Q19.2 4.8 19.2 7 V17 Q19.2 19.2 17 19.2 H7 Q4.8 19.2 4.8 17 V7 Q4.8 4.8 7 4.8 Z',
  ],
  CdGlyph.home: <String>[
    'M3.4 11.2 L12 3.6 L20.6 11.2',
    'M5.6 9.4 V18.8 Q5.6 20.4 7.2 20.4 H16.8 Q18.4 20.4 18.4 18.8 V9.4',
    'M9.8 20.4 V14.6 H14.2 V20.4',
  ],
  CdGlyph.back: <String>[
    'M19.6 12 H4.4',
    'M10.4 6 L4.4 12 L10.4 18',
  ],
  CdGlyph.forward: <String>[
    'M4.4 12 H19.6',
    'M13.6 6 L19.6 12 L13.6 18',
  ],
  CdGlyph.terminal: <String>[
    'M4.4 4.6 H19.6 Q21 4.6 21 6 V18 Q21 19.4 19.6 19.4 H4.4 Q3 19.4 3 18 V6 Q3 4.6 4.4 4.6 Z',
    'M7.2 9.2 L10.8 12.2 L7.2 15.2',
    'M12.6 15.4 H16.8',
  ],
  CdGlyph.scan: <String>[
    'M3.6 9.2 V5.8 Q3.6 4.2 5.2 4.2 H8.6',
    'M15.4 4.2 H18.8 Q20.4 4.2 20.4 5.8 V9.2',
    'M20.4 14.8 V18.2 Q20.4 19.8 18.8 19.8 H15.4',
    'M8.6 19.8 H5.2 Q3.6 19.8 3.6 18.2 V14.8',
    'O 12 12 3.6',
  ],
  CdGlyph.broadcast: <String>[
    'O 12 12 2.2',
    'M8.1 15.9 A5.5 5.5 0 0 1 15.9 15.9',
    'M5.2 18.8 A9.8 9.8 0 0 1 18.8 18.8',
    'M12 14.4 V21',
  ],
  CdGlyph.link: <String>[
    'M10.2 13.4 A5 5 0 0 0 17.4 14.2 L20.4 11.2 A5 5 0 0 0 13.3 4.1 L11.6 5.8',
    'M13.8 10.6 A5 5 0 0 0 6.6 9.8 L3.6 12.8 A5 5 0 0 0 10.7 19.9 L12.4 18.2',
  ],
  CdGlyph.play: <String>[
    'M7.4 4.4 L19.6 12 L7.4 19.6 Z',
  ],
  CdGlyph.save: <String>[
    'M5.2 4 H16.2 L20 7.8 V18.8 Q20 20.6 18.2 20.6 H5.2 Q3.4 20.6 3.4 18.8 V5.8 Q3.4 4 5.2 4 Z',
    'M7.6 4 V9.4 H15.2 V4',
    'M7.4 20.6 V14.2 H16.6 V20.6',
  ],
  CdGlyph.rotate: <String>[
    'M4.4 12 A7.6 7.6 0 0 1 18.4 7.4',
    'M18.4 3.2 V7.4 H14.2',
    'M19.6 12 A7.6 7.6 0 0 1 5.6 16.6',
    'M5.6 20.8 V16.6 H9.8',
  ],
  CdGlyph.shuffle: <String>[
    'M3.4 7 H7.2 L16.8 17 H20.6',
    'M17.2 13.8 L20.6 17 L17.2 20.2',
    'M3.4 17 H7.2 L16.8 7 H20.6',
    'M17.2 3.8 L20.6 7 L17.2 10.2',
  ],
  CdGlyph.key: <String>[
    'O 15.6 8.4 4.2',
    'M12.6 11.4 L4.2 19.8',
    'M7.4 16.8 L9.8 19.2',
    'M10 14.2 L12.2 16.4',
  ],
  CdGlyph.keyPsk: <String>[
    'O 12 7.2 3.8',
    'M12 11 V21',
    'M12 17.2 H15.6',
    'M12 14.2 H14.8',
  ],
  CdGlyph.server: <String>[
    'M4.2 4.4 H19.8 Q20.6 4.4 20.6 5.2 V9.2 Q20.6 10 19.8 10 H4.2 Q3.4 10 3.4 9.2 V5.2 Q3.4 4.4 4.2 4.4 Z',
    'M4.2 14 H19.8 Q20.6 14 20.6 14.8 V18.8 Q20.6 19.6 19.8 19.6 H4.2 Q3.4 19.6 3.4 18.8 V14.8 Q3.4 14 4.2 14 Z',
    'M10.4 7.2 H17.2',
    'M10.4 16.8 H17.2',
  ],
  CdGlyph.door: <String>[
    'M5.8 21 V4.8 Q5.8 3.4 7.2 3.4 H16.8 Q18.2 3.4 18.2 4.8 V21',
    'M3.4 21 H20.6',
    'O 14.3 12.2 0.9',
  ],
  CdGlyph.devices: <String>[
    'M4.8 5.2 H14.2 Q15.6 5.2 15.6 6.6 V13.4 Q15.6 14.8 14.2 14.8 H4.8 Q3.4 14.8 3.4 13.4 V6.6 Q3.4 5.2 4.8 5.2 Z',
    'M9.5 14.8 V18.4',
    'M6.4 18.4 H12.6',
    'M17.4 9 H20.2 Q20.8 9 20.8 9.6 V19.4 Q20.8 20 20.2 20 H17.4 Q16.8 20 16.8 19.4 V9.6 Q16.8 9 17.4 9 Z',
  ],
  CdGlyph.eye: <String>[
    'M2.8 12 C5.6 7.6 8.8 5.6 12 5.6 C15.2 5.6 18.4 7.6 21.2 12 C18.4 16.4 15.2 18.4 12 18.4 C8.8 18.4 5.6 16.4 2.8 12 Z',
    'O 12 12 3.2',
  ],
  CdGlyph.eyeOff: <String>[
    'M2.8 12 C5.6 7.6 8.8 5.6 12 5.6 C15.2 5.6 18.4 7.6 21.2 12 C18.4 16.4 15.2 18.4 12 18.4 C8.8 18.4 5.6 16.4 2.8 12 Z',
    'O 12 12 3.2',
    'M4.2 4 L19.8 20',
  ],
  CdGlyph.swap: <String>[
    'M8 4.2 V19.6',
    'M4.6 16.2 L8 19.6 L11.4 16.2',
    'M16 19.8 V4.4',
    'M12.6 7.8 L16 4.4 L19.4 7.8',
  ],
  CdGlyph.verifyDoc: <String>[
    'M6.4 3.2 H13.6 L18.6 8.2 V18.8 Q18.6 20.6 16.8 20.6 H6.4 Q4.6 20.6 4.6 18.8 V5 Q4.6 3.2 6.4 3.2 Z',
    'M13.6 3.2 V8.2 H18.6',
    'M8.4 13.8 L10.8 16.2 L14.8 11.6',
  ],
  CdGlyph.error: <String>[
    'M8.2 3.4 H15.8 L20.6 8.2 V15.8 L15.8 20.6 H8.2 L3.4 15.8 V8.2 Z',
    'M12 7.6 V13',
  ],
  CdGlyph.cancel: <String>[
    'O 12 12 8.4',
    'M9.2 9.2 L14.8 14.8',
    'M14.8 9.2 L9.2 14.8',
  ],
  CdGlyph.palette: <String>[
    'O 12 12 8.2',
    'M12 3.8 V20.2',
  ],
  CdGlyph.translate: <String>[
    'O 12 12 8.4',
    'M3.6 12 H20.4',
    'M12 3.6 A4.8 8.4 0 0 1 12 20.4 A4.8 8.4 0 0 1 12 3.6 Z',
  ],
  CdGlyph.book: <String>[
    'M12 6.6 C10 4.9 7.4 4.2 4 4.2 V18.6 C7.4 18.6 10 19.3 12 21 C14 19.3 16.6 18.6 20 18.6 V4.2 C16.6 4.2 14 4.9 12 6.6 Z',
    'M12 6.6 V21',
  ],
  CdGlyph.help: <String>[
    'O 12 12 8.4',
    'M9.1 9.6 A2.9 2.9 0 1 1 12.6 12.7 C12.2 13 12 13.4 12 14.2',
  ],
  CdGlyph.checkCircle: <String>[
    'O 12 12 8.4',
    'M8.2 12.4 L11 15.2 L15.9 9.8',
  ],
  CdGlyph.check: <String>[
    'M4.6 12.6 L9.6 17.6 L19.4 6.6',
  ],
  CdGlyph.circle: <String>[
    'O 12 12 7.8',
  ],
  CdGlyph.chevron: <String>[
    'M5.6 9.2 L12 15.6 L18.4 9.2',
  ],
};

const Map<CdGlyph, List<String>> _cdGlyphFills = <CdGlyph, List<String>>{
  CdGlyph.send: <String>[],
  CdGlyph.qr: <String>[
    'M5.4 5.4 H7.8 V7.8 H5.4 Z',
    'M16.2 5.4 H18.6 V7.8 H16.2 Z',
    'M5.4 16.2 H7.8 V18.6 H5.4 Z',
    'M18.4 14.4 H20.4 V16.4 H18.4 Z',
    'M14.4 18.4 H16.4 V20.4 H14.4 Z',
  ],
  CdGlyph.warning: <String>['O 12 16.4 1.15'],
  CdGlyph.stop: <String>['M9.2 9.2 H14.8 V14.8 H9.2 Z'],
  CdGlyph.scan: <String>['O 12 12 1.3'],
  CdGlyph.error: <String>['O 12 16.4 1.15'],
  CdGlyph.help: <String>['O 12 17 1.15'],
  CdGlyph.palette: <String>['M12 3.8 A8.2 8.2 0 0 1 12 20.2 Z'],
  CdGlyph.door: <String>['O 14.3 12.2 0.9'],
  CdGlyph.key: <String>['O 15.6 8.4 1.2'],
  CdGlyph.keyPsk: <String>['O 12 7.2 1.2'],
  CdGlyph.server: <String>['O 7 7.2 0.95', 'O 7 16.8 0.95'],
  CdGlyph.devices: <String>['M18.4 17.4 H19.2 V18.2 H18.4 Z'],
};

final Map<CdGlyph, _GlyphGeom> _cdGlyphCache = <CdGlyph, _GlyphGeom>{};

_GlyphGeom _cdGlyphGeom(CdGlyph g) {
  return _cdGlyphCache.putIfAbsent(g, () {
    final strokes = (_cdGlyphStrokes[g] ?? const <String>[]).map(_cdPath).toList(growable: false);
    final fills = (_cdGlyphFills[g] ?? const <String>[]).map(_cdPath).toList(growable: false);
    return _GlyphGeom(strokes: strokes, fills: fills);
  });
}

// 每个主题的徽记（emblem）：欢迎页顶部与主题色板用，形状与图标同源但更有主题个性。
const Map<String, List<String>> _cdEmblemStrokes = <String, List<String>>{
  'matrix': <String>[
    'M3.2 4.4 H20.8 V19.6 H3.2 Z',
    'M7 9 L10.4 12 L7 15',
    'M12.4 15 H17.2',
    'M3.2 4.4 H5.8 V7 H3.2 Z',
    'M18.2 17 H20.8 V19.6 H18.2 Z',
  ],
  'amber': <String>[
    'M4.4 4 H19.6 Q20.6 4 20.6 5 V15.4 Q20.6 16.4 19.6 16.4 H4.4 Q3.4 16.4 3.4 15.4 V5 Q3.4 4 4.4 4 Z',
    'M9 20 H15',
    'M12 16.4 V20',
    'M7.2 8.8 L9.8 11 L7.2 13.2',
    'M11.4 13.2 H15.2',
  ],
  'cyber': <String>[
    'M12 2.6 L20.2 7.3 V16.7 L12 21.4 L3.8 16.7 V7.3 Z',
    'M13.4 6 L8.4 12.7 H12.2 L10.6 18 L15.6 11.3 H11.8 Z',
  ],
  'ice': <String>[
    'M12 3.4 L19.4 7.6 V16.4 L12 20.6 L4.6 16.4 V7.6 Z',
    'M12 6.6 V17.4',
    'M7.3 9.2 L16.7 14.8',
    'M16.7 9.2 L7.3 14.8',
  ],
  'crimson': <String>[
    'M12 3.4 L20.8 19.2 H3.2 Z',
    'M12 9 V13.6',
    'M2.2 4.2 V1.8 H4.6',
    'M21.8 4.2 V1.8 H19.4',
    'M2.2 19.8 V22.2 H4.6',
    'M21.8 19.8 V22.2 H19.4',
  ],
  'vapor': <String>[
    'O 12 10.6 5.6',
    'M2.6 16.4 H21.4',
    'M5.2 20 H18.8',
    'M6.2 6 L4.6 4.2',
    'M12 2.8 V4.8',
    'M17.8 6 L19.4 4.2',
  ],
  'mono': <String>[
    'O 9.2 12 6.6',
    'O 14.8 12 6.6',
    'M6.2 12 H17.8',
  ],
};

const Map<String, List<String>> _cdEmblemFills = <String, List<String>>{
  'amber': <String>['O 12 12.4 1.15'],
  'crimson': <String>['O 12 16.2 1.15'],
  'vapor': <String>['O 12 10.6 2.2'],
  'matrix': <String>['M6.4 16.4 H8.8 V18.8 H6.4 Z'],
};

final Map<String, _GlyphGeom> _cdEmblemCache = <String, _GlyphGeom>{};

_GlyphGeom _cdEmblemGeom(String id) {
  return _cdEmblemCache.putIfAbsent(id, () {
    final key = _cdEmblemStrokes.containsKey(id) ? id : 'mono';
    return _GlyphGeom(
      strokes: _cdEmblemStrokes[key]!.map(_cdPath).toList(growable: false),
      fills: (_cdEmblemFills[key] ?? const <String>[]).map(_cdPath).toList(growable: false),
    );
  });
}

// ---------------------------------------------------------------------------
// 按主题画法绘制 24×24 矢量
// ---------------------------------------------------------------------------

void _cdStroke(Canvas c, List<Path> paths, Paint p) {
  for (final path in paths) {
    c.drawPath(path, p);
  }
}

Paint _cdPaint({
  required Color color,
  required double width,
  StrokeCap cap = StrokeCap.round,
  StrokeJoin join = StrokeJoin.round,
  double? blur,
  PaintingStyle style = PaintingStyle.stroke,
}) {
  return Paint()
    ..style = style
    ..color = color
    ..strokeWidth = width
    ..strokeCap = cap
    ..strokeJoin = join
    ..isAntiAlias = true
    ..maskFilter = blur == null ? null : ui.MaskFilter.blur(ui.BlurStyle.normal, blur);
}

void _cdPaintFlavor(
  Canvas canvas,
  _GlyphGeom geom,
  CdIntroTheme theme,
  Color color,
  double displaySize, {
  bool emblem = false,
}) {
  final flavor = cdIconFlavorOf(theme);
  // 小尺寸图标适当加粗，保证 16px 下仍清晰
  final boost = displaySize > 0 ? (20.0 / displaySize).clamp(1.0, 1.55) : 1.0;
  final accentMix = Color.lerp(color, theme.accent, 0.6)!;
  final lightMix = Color.lerp(color, Colors.white, 0.45)!;

  switch (flavor) {
    case CdIconFlavor.pixel:
      // 像素偏移重影（伪故障）+ 方块笔触
      canvas.save();
      canvas.translate(1.0, 1.0);
      _cdStroke(canvas, geom.strokes, _cdPaint(color: color.withValues(alpha: 0.42), width: 1.85 * boost, cap: StrokeCap.square, join: StrokeJoin.miter));
      for (final f in geom.fills) {
        canvas.drawPath(f, _cdPaint(color: color.withValues(alpha: 0.42), width: 1, style: PaintingStyle.fill));
      }
      canvas.restore();
      _cdStroke(canvas, geom.strokes, _cdPaint(color: color, width: 1.85 * boost, cap: StrokeCap.square, join: StrokeJoin.miter));
      for (final f in geom.fills) {
        canvas.drawPath(f, _cdPaint(color: color, width: 1, style: PaintingStyle.fill));
      }
      if (displaySize >= 17) {
        final bit = Paint()..color = color.withValues(alpha: 0.85);
        final bit2 = Paint()..color = accentMix.withValues(alpha: 0.75);
        if (!emblem) {
          canvas.drawRect(Rect.fromLTWH(21.4, 2.2, 1.4, 1.4), bit);
          canvas.drawRect(Rect.fromLTWH(1.4, 20.4, 1.4, 1.4), bit2);
        } else {
          canvas.drawRect(Rect.fromLTWH(1.6, 1.6, 1.4, 1.4), bit2);
        }
      }
    case CdIconFlavor.phosphor:
      // CRT 荧光：外晕 + 亮芯（小尺寸收敛光晕，避免糊成一团）
      final gs = (displaySize / 24.0).clamp(0.42, 1.0);
      _cdStroke(
        canvas,
        geom.strokes,
        _cdPaint(
          color: color.withValues(alpha: 0.30 + 0.22 * gs),
          width: (2.5 + 0.9 * gs) * boost,
          blur: (0.7 + 0.9 * gs) * boost,
        ),
      );
      for (final f in geom.fills) {
        canvas.drawPath(f, _cdPaint(color: color.withValues(alpha: 0.28 + 0.27 * gs), width: 1, style: PaintingStyle.fill, blur: 0.6 + 0.8 * gs));
      }
      _cdStroke(canvas, geom.strokes, _cdPaint(color: color, width: 1.78 * boost, cap: StrokeCap.round, join: StrokeJoin.round));
      _cdStroke(canvas, geom.strokes, _cdPaint(color: lightMix.withValues(alpha: 0.35 + 0.38 * gs), width: 0.56 * boost, cap: StrokeCap.round, join: StrokeJoin.round));
      for (final f in geom.fills) {
        canvas.drawPath(f, _cdPaint(color: color, width: 1, style: PaintingStyle.fill));
      }
    case CdIconFlavor.neon:
      // 霓虹管：锐利折角 + 辉光 + 转角取景框
      _cdStroke(canvas, geom.strokes, _cdPaint(color: color.withValues(alpha: 0.55), width: 2.7 * boost, blur: 2.4 * boost));
      _cdStroke(canvas, geom.strokes, _cdPaint(color: color, width: 1.65 * boost, cap: StrokeCap.round, join: StrokeJoin.miter));
      _cdStroke(canvas, geom.strokes, _cdPaint(color: lightMix.withValues(alpha: 0.55), width: 0.55 * boost, cap: StrokeCap.round, join: StrokeJoin.miter));
      for (final f in geom.fills) {
        canvas.drawPath(f, _cdPaint(color: color, width: 1, style: PaintingStyle.fill));
      }
      if (displaySize >= 19 && !emblem) {
        final tick = _cdPaint(color: accentMix.withValues(alpha: 0.85), width: 1.25, cap: StrokeCap.square, join: StrokeJoin.miter);
        final a = Path()
          ..moveTo(1.2, 4.6)
          ..lineTo(1.2, 1.2)
          ..lineTo(4.6, 1.2);
        final b = Path()
          ..moveTo(22.8, 19.4)
          ..lineTo(22.8, 22.8)
          ..lineTo(19.4, 22.8);
        canvas.drawPath(a, tick);
        canvas.drawPath(b, tick);
      }
    case CdIconFlavor.crystal:
      // 冰晶：外圈霜雾双线 + 细锐内线 + 角钻
      _cdStroke(canvas, geom.strokes, _cdPaint(color: color.withValues(alpha: 0.21), width: 3.1 * boost, cap: StrokeCap.round, join: StrokeJoin.round));
      _cdStroke(canvas, geom.strokes, _cdPaint(color: color, width: 1.18 * boost, cap: StrokeCap.round, join: StrokeJoin.round));
      for (final f in geom.fills) {
        canvas.drawPath(f, _cdPaint(color: color, width: 1, style: PaintingStyle.fill));
      }
      if (displaySize >= 19 && !emblem) {
        final d = Path()
          ..moveTo(21.3, 3.4)
          ..lineTo(22.5, 4.6)
          ..lineTo(21.3, 5.8)
          ..lineTo(20.1, 4.6)
          ..close();
        canvas.drawPath(d, _cdPaint(color: lightMix.withValues(alpha: 0.95), width: 1, style: PaintingStyle.fill));
      }
    case CdIconFlavor.hazard:
      // 警戒：重描边 + 半透明体块 + 四角瞄准刻度
      for (final f in geom.fills) {
        canvas.drawPath(f, _cdPaint(color: color.withValues(alpha: 0.30), width: 1, style: PaintingStyle.fill));
      }
      _cdStroke(canvas, geom.strokes, _cdPaint(color: color.withValues(alpha: 0.22), width: 3.7 * boost, cap: StrokeCap.butt, join: StrokeJoin.miter));
      _cdStroke(canvas, geom.strokes, _cdPaint(color: color, width: 2.15 * boost, cap: StrokeCap.butt, join: StrokeJoin.miter));
      for (final f in geom.fills) {
        canvas.drawPath(f, _cdPaint(color: color, width: 1, style: PaintingStyle.fill));
      }
      if (displaySize >= 19 && !emblem) {
        final tick = _cdPaint(color: color.withValues(alpha: 0.62), width: 1.3, cap: StrokeCap.square, join: StrokeJoin.miter);
        final corners = <List<double>>[
          <double>[0.8, 4.6, 0.8, 0.8, 4.6, 0.8],
          <double>[19.4, 0.8, 23.2, 0.8, 23.2, 4.6],
          <double>[0.8, 19.4, 0.8, 23.2, 4.6, 23.2],
          <double>[23.2, 19.4, 23.2, 23.2, 19.4, 23.2],
        ];
        for (final c in corners) {
          canvas.drawPath(
            Path()
              ..moveTo(c[0], c[1])
              ..lineTo(c[2], c[3])
              ..lineTo(c[4], c[5]),
            tick,
          );
        }
      }
    case CdIconFlavor.chroma:
      // 色散双影：左偏移取强调色、右偏移取高光色（小尺寸收敛偏移量，避免糊）
      final off = (displaySize / 24.0).clamp(0.45, 1.0);
      canvas.save();
      canvas.translate(-1.15 * off, 0.35 * off);
      _cdStroke(canvas, geom.strokes, _cdPaint(color: accentMix.withValues(alpha: 0.72), width: 1.75 * boost, cap: StrokeCap.round, join: StrokeJoin.round));
      canvas.restore();
      canvas.save();
      canvas.translate(1.15 * off, -0.35 * off);
      _cdStroke(canvas, geom.strokes, _cdPaint(color: lightMix.withValues(alpha: 0.62), width: 1.75 * boost, cap: StrokeCap.round, join: StrokeJoin.round));
      canvas.restore();
      _cdStroke(canvas, geom.strokes, _cdPaint(color: color.withValues(alpha: 0.35), width: 2.4 * boost, blur: 1.6 * boost));
      _cdStroke(canvas, geom.strokes, _cdPaint(color: color, width: 1.7 * boost, cap: StrokeCap.round, join: StrokeJoin.round));
      for (final f in geom.fills) {
        canvas.drawPath(f, _cdPaint(color: color, width: 1, style: PaintingStyle.fill));
      }
    case CdIconFlavor.hairline:
      _cdStroke(canvas, geom.strokes, _cdPaint(color: color, width: 1.38 * boost, cap: StrokeCap.butt, join: StrokeJoin.miter));
      for (final f in geom.fills) {
        canvas.drawPath(f, _cdPaint(color: color, width: 1, style: PaintingStyle.fill));
      }
  }
}

class _CdGlyphPainter extends CustomPainter {
  const _CdGlyphPainter({
    required this.geom,
    required this.theme,
    required this.color,
    required this.displaySize,
    this.emblem = false,
  });

  final _GlyphGeom geom;
  final CdIntroTheme theme;
  final Color color;
  final double displaySize;
  final bool emblem;

  @override
  void paint(Canvas canvas, Size size) {
    final side = math.min(size.width, size.height);
    if (side <= 0) return;
    canvas.save();
    canvas.translate((size.width - side) / 2, (size.height - side) / 2);
    canvas.scale(side / 24.0);
    _cdPaintFlavor(canvas, geom, theme, color, displaySize, emblem: emblem);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _CdGlyphPainter old) {
    return old.geom != geom || old.theme.id != theme.id || old.color != color || old.displaySize != displaySize || old.emblem != emblem;
  }
}

/// 主题化矢量图标。默认取当前应用主题与主色，可显式指定 [theme]/[color]。
class CdIcon extends StatelessWidget {
  const CdIcon(
    this.glyph, {
    super.key,
    this.size = 20,
    this.color,
    this.theme,
  });

  final CdGlyph glyph;
  final double size;
  final Color? color;
  final CdIntroTheme? theme;

  @override
  Widget build(BuildContext context) {
    final t = theme ?? cdThemeOf(context);
    final c = color ?? Theme.of(context).colorScheme.primary;
    return SizedBox.square(
      dimension: size,
      child: CustomPaint(
        painter: _CdGlyphPainter(geom: _cdGlyphGeom(glyph), theme: t, color: c, displaySize: size),
      ),
    );
  }
}

/// 主题徽记：每个主题一个专属图形，绘制时套用该主题的图标笔触风格。
class CdEmblem extends StatelessWidget {
  const CdEmblem({super.key, required this.theme, this.size = 44, this.color});

  final CdIntroTheme theme;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = color ?? theme.primary;
    return SizedBox.square(
      dimension: size,
      child: CustomPaint(
        painter: _CdGlyphPainter(geom: _cdEmblemGeom(theme.id), theme: theme, color: c, displaySize: size, emblem: true),
      ),
    );
  }
}

/// 徽记底座：外圈光晕 + 主题化外框（锐利主题用方框，其余用圆环）。
class CdEmblemBadge extends StatelessWidget {
  const CdEmblemBadge({super.key, required this.theme, this.size = 56, this.glow = true});

  final CdIntroTheme theme;
  final double size;
  final bool glow;

  @override
  Widget build(BuildContext context) {
    final sharp = cdSharpFrame(theme);
    final pad = size * 0.28;
    return Container(
      width: size + pad * 2,
      height: size + pad * 2,
      decoration: BoxDecoration(
        shape: sharp ? BoxShape.rectangle : BoxShape.circle,
        borderRadius: sharp ? BorderRadius.circular(theme.cardRadius + 8) : null,
        gradient: RadialGradient(
          colors: <Color>[theme.primary.withValues(alpha: 0.26), theme.bg.withValues(alpha: 0.0)],
        ),
        border: Border.all(color: theme.primary.withValues(alpha: 0.50), width: 1.2),
        boxShadow: glow
            ? <BoxShadow>[BoxShadow(color: theme.primary.withValues(alpha: 0.26), blurRadius: 30, spreadRadius: -6)]
            : const <BoxShadow>[],
      ),
      alignment: Alignment.center,
      child: CdEmblem(theme: theme, size: size),
    );
  }
}
