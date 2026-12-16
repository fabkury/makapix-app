// The default Binding table (DESIGN.md §4, hybrid convention): platform Primary chords for
// system-ish commands, single-letter tool mnemonics designed for Makapix's own tool grid.
// "Primary" resolves to ⌘ on Apple platforms and Ctrl elsewhere at match time (chords.dart).
// As-built amendments to the design draft: X swaps with the PREVIOUS color (the editor has no
// secondary color), and Primary+V switches to the CopyPaste tool before starting the paste draft.
// Arrow keys are deliberately unbound (reserved for a future precision-cursor nudge).
import 'package:flutter/services.dart';

import 'chords.dart';

/// The resolved Binding set the dispatcher matches against: command id → its Chords
/// (most Commands have one; a second entry is an alias, e.g. Redo's Primary+Y).
typedef BindingTable = Map<String, List<Chord>>;

/// Commands that ship without a key, by decision. Every other Command has a default Chord.
const Set<String> kUnboundByDefault = {'frame.toggleHidden'};

BindingTable defaultBindings() {
  Chord c(LogicalKeyboardKey key) => Chord(key);
  Chord s(LogicalKeyboardKey key) => Chord(key, shift: true);
  Chord p(LogicalKeyboardKey key) => Chord(key, primary: true);
  Chord sp(LogicalKeyboardKey key) => Chord(key, shift: true, primary: true);
  Chord a(LogicalKeyboardKey key) => Chord(key, alt: true);

  return {
    // Draft + playback (Enter/Esc are shared; registry order resolves — commands.dart)
    'draft.commit': [c(LogicalKeyboardKey.enter)],
    'draft.cancel': [c(LogicalKeyboardKey.escape)],
    'playback.toggle': [c(LogicalKeyboardKey.enter)],
    'playback.stop': [c(LogicalKeyboardKey.escape)],
    // Edit
    'edit.undo': [p(LogicalKeyboardKey.keyZ)],
    'edit.redo': [sp(LogicalKeyboardKey.keyZ), p(LogicalKeyboardKey.keyY)],
    'edit.history': [const Chord(LogicalKeyboardKey.keyZ, alt: true, primary: true)],
    'edit.copy': [p(LogicalKeyboardKey.keyC)],
    'edit.paste': [p(LogicalKeyboardKey.keyV)],
    'edit.selectAll': [p(LogicalKeyboardKey.keyA)],
    'edit.deselect': [p(LogicalKeyboardKey.keyD)],
    // Tools
    'tool.pencil': [c(LogicalKeyboardKey.keyP)],
    'tool.brush': [c(LogicalKeyboardKey.keyB)],
    'tool.airbrush': [c(LogicalKeyboardKey.keyA)],
    'tool.eraser': [c(LogicalKeyboardKey.keyE)],
    'tool.fill': [c(LogicalKeyboardKey.keyG)],
    'tool.outline': [c(LogicalKeyboardKey.keyQ)], // the last unbound letter (2026-09-04 rider)
    'tool.gradient': [s(LogicalKeyboardKey.keyG)],
    'tool.line': [c(LogicalKeyboardKey.keyL)],
    'tool.curve': [s(LogicalKeyboardKey.keyC)], // C alone is Copy
    'tool.shape': [c(LogicalKeyboardKey.keyU)],
    'tool.ruler': [c(LogicalKeyboardKey.keyK)],
    // T and Shift+T were taken long before the Text tool (ADR 0039); Shift+A reads as "Aa".
    'tool.text': [s(LogicalKeyboardKey.keyA)],
    'tool.emoji': [s(LogicalKeyboardKey.keyM)], // M for eMoji; every plain letter is taken
    'tool.dodge': [c(LogicalKeyboardKey.keyO)],
    'tool.burn': [s(LogicalKeyboardKey.keyO)],
    'tool.blur': [s(LogicalKeyboardKey.keyB)], // pairs with B = Brush (ADR 0047)
    'tool.pick': [c(LogicalKeyboardKey.keyI)],
    'tool.move': [c(LogicalKeyboardKey.keyV)],
    'tool.copyPaste': [c(LogicalKeyboardKey.keyC)],
    'tool.select': [c(LogicalKeyboardKey.keyM)],
    'tool.selectColor': [c(LogicalKeyboardKey.keyW)],
    'tool.selectLayer': [s(LogicalKeyboardKey.keyW)],
    'tool.hsv': [c(LogicalKeyboardKey.keyH)],
    'tool.brightness': [s(LogicalKeyboardKey.keyH)],
    'tool.levels': [s(LogicalKeyboardKey.keyL)],
    'tool.flip': [c(LogicalKeyboardKey.keyF)],
    'tool.rotate': [c(LogicalKeyboardKey.keyR)],
    'tool.resize': [s(LogicalKeyboardKey.keyR)],
    'tool.invert': [p(LogicalKeyboardKey.keyI)],
    'tool.play': [s(LogicalKeyboardKey.keyP)],
    'tool.hand': [s(LogicalKeyboardKey.keyV)], // pairs with V = Move (ADR 0048)
    'tool.echo': [s(LogicalKeyboardKey.keyE)], // ADR 0049
    'tool.mirror': [s(LogicalKeyboardKey.keyJ)], // pairs with J = cycle the mirror mode (ADR 0054)
    // Every letter was taken by ADR 0057: Wrap pairs on Q, next to J's Mirror pair.
    'tool.wrap': [s(LogicalKeyboardKey.keyQ)],
    'tool.onion': [a(LogicalKeyboardKey.keyN)], // pairs with N = onion skin on/off (ADR 0087)
    // Frames
    'frame.prev': [c(LogicalKeyboardKey.comma)],
    'frame.next': [c(LogicalKeyboardKey.period)],
    'frame.add': [s(LogicalKeyboardKey.keyN)],
    'frame.duplicate': [s(LogicalKeyboardKey.keyD)],
    'frame.delete': [p(LogicalKeyboardKey.backspace)],
    // Hide or show the frame (ADR 0082): no key by decision, so nobody hides a frame by
    // accident. Listed so a stored bindings file can give it one.
    'frame.toggleHidden': [],
    // Layers
    'layer.up': [a(LogicalKeyboardKey.bracketRight)],
    'layer.down': [a(LogicalKeyboardKey.bracketLeft)],
    'layer.add': [sp(LogicalKeyboardKey.keyN)],
    // View
    'view.zoomIn': [p(LogicalKeyboardKey.equal)],
    'view.zoomOut': [p(LogicalKeyboardKey.minus)],
    'view.zoomFit': [p(LogicalKeyboardKey.digit0)],
    'view.zoom100': [p(LogicalKeyboardKey.digit1)],
    // Color / brush
    'symmetry.cycle': [c(LogicalKeyboardKey.keyJ)], // J and Q were the unbound letters (ADR 0026)
    'wrap.cycle': [a(LogicalKeyboardKey.keyQ)], // ADR 0057
    'onion.toggle': [c(LogicalKeyboardKey.keyN)], // N has switched onion skin since the first keyboard
    'color.swap': [c(LogicalKeyboardKey.keyX)],
    'brush.sizeUp': [c(LogicalKeyboardKey.bracketRight)],
    'brush.sizeDown': [c(LogicalKeyboardKey.bracketLeft)],
    // File / panels
    'doc.save': [p(LogicalKeyboardKey.keyS)],
    'doc.export': [sp(LogicalKeyboardKey.keyE)],
    'sheet.timeline': [c(LogicalKeyboardKey.keyT)],
    'page.frames': [s(LogicalKeyboardKey.keyT)], // pairs with T like O/Shift+O and P/Shift+P (ADR 0031)
    'sheet.layers': [c(LogicalKeyboardKey.keyY)],
    'page.layers': [s(LogicalKeyboardKey.keyY)], // pairs with Y like T/Shift+T (ADR 0033)
    'help.keyboard': [s(LogicalKeyboardKey.slash)], // "?" (Shift+/ folds onto slash)
  };
}
