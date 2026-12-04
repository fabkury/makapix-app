// The neutral top-level shell hosting the app's two co-equal pillars: the **Club**
// social layer (the launch experience) and the **Editor** (the animated pixel-art
// editor). Neither pillar is "the app" — this shell hosts both as peers.
//
// The app opens on the Club pillar (signed-out users land on Club's own welcome /
// sign-in funnel) — unless the user last left in the editor within the past 24 h, in which
// case it opens there (ADR 0035; the rule lives in launch_pillar.dart, the decision in
// `main()`). There is no persistent pillar-switching chrome (no bottom bar / rail):
// navigation is in-content — the Club's top-bar "Contribute" button opens the editor (also
// available, without signing in, on the welcome page), and the editor's ☰ menu → "Club"
// returns to the hub.
//
// Only the ACTIVE pillar is mounted at a time. Keeping both pillar `Scaffold`s mounted
// simultaneously (e.g. via IndexedStack) corrupts the Windows accessibility tree and
// crashes the app on resize ("Failed to update ui::AXTree: Nodes left pending"). Club's
// state survives remounts via its Riverpod providers; the editor preserves its in-progress
// document across switches (and crashes) by autosaving it to the on-disk drawing library
// (see editor_page.persistence.dart) and reloading it on re-entry.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../club/edit/club_edit_request.dart';
import '../club/state/edit_bridge.dart';
import '../club/state/push_controller.dart';
import '../club/ui/club_pillar.dart';
import '../editor/editor_page.dart';
import '../editor/tap_again.dart';
import '../l10n/l10n.dart';
import 'launch_pillar.dart';

/// How long the first system back at the editor's root waits for the second one that leaves
/// for the Club; also how long the hint stays up.
const Duration kExitToClubBackWindow = Duration(seconds: 2);

class AppShell extends ConsumerStatefulWidget {
  const AppShell({
    super.key,
    this.clubPillar = const ClubPillar(),
    this.editorPillar = const EditorPage(),
  });

  /// The social pillar (the launch experience). Overridable so tests can mount the
  /// shell without the editor's FFI engine.
  final Widget clubPillar;

  /// The editor pillar (reachable without login via the center ⊕ Create button).
  final Widget editorPillar;

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> with WidgetsBindingObserver {
  static const int _club = 0, _editor = 1;

  late int _index; // the launch pillar: Club, or the editor when last used recently

  /// Armed by the first system back at the editor's root (see [_backFromEditor]).
  final _exitArm = TapAgainArm(window: kExitToClubBackWindow);

  AppPillar get _pillar => _index == _editor ? AppPillar.editor : AppPillar.club;

  @override
  void initState() {
    super.initState();
    _index = ref.read(launchPillarProvider) == AppPillar.editor ? _editor : _club;
    // (activePillarProvider already starts from launchPillarProvider — no write needed here.)
    WidgetsBinding.instance.addObserver(this);
    // Keep the memory's clock rolling from launch, so a session that never switches pillars
    // still counts as "used the editor today".
    LaunchPillarMemory.stamp(_pillar);
    unawaited(_routePushTaps());
  }

  /// A tapped OS notification opens the Club, whichever pillar the app is on or would launch
  /// on: the router stores the tap and bumps `openClubProvider`, and the Club home navigates
  /// to what it is about. It is started here, not in the Club, so that a tap which cold-starts
  /// the app into the editor still lands. Only on an install that has a push token registered
  /// ([PushUseMemory]): nobody else gets notifications, and for them the app does not start
  /// the push service at launch at all. Nothing here waits on the network (ADR 0035).
  Future<void> _routePushTaps() async {
    if (!await PushUseMemory.read() || !mounted) return;
    unawaited(ref.read(pushTapRouterProvider).start());
  }

  @override
  void dispose() {
    _exitArm.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Going to the background is the last reliable moment before a possible OS kill: stamp the
    // pillar then, so "last used" reflects when the user actually left, not when they switched.
    if (state == AppLifecycleState.paused || state == AppLifecycleState.detached) {
      LaunchPillarMemory.stamp(_pillar);
    }
  }

  /// The system back gesture at the editor's root, which leaves for the Club. Leaving unmounts
  /// the editor and frees its engine: the drawing survives through autosave, the undo history
  /// does not. A back swipe is easy to make by accident mid-drawing, so the first one only arms
  /// the exit and says so; a second one inside the window leaves. The ☰ → "Exit to Club" item
  /// is deliberate and stays immediate.
  void _backFromEditor() {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (_exitArm.tap()) {
      messenger?.removeCurrentSnackBar(); // the hint must not ride along onto the Club
      _select(_club);
      return;
    }
    messenger
      ?..removeCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(context.l10n.editorBackAgainToExit),
        duration: kExitToClubBackWindow,
      ));
  }

  void _select(int i) {
    _exitArm.disarm(); // any pillar switch ends a pending back-to-exit
    if (_index != i) {
      setState(() => _index = i);
      // Mirror the mounted pillar for pillar-gated providers (player poll etc.). [battery F8]
      ref.read(activePillarProvider.notifier).state = _pillar;
      LaunchPillarMemory.stamp(_pillar);
    }
  }

  @override
  Widget build(BuildContext context) {
    // Club → editor remix bridge: when a Club page requests an edit, surface the editor
    // pillar. EditorPage's own listener consumes the request (loads the bytes + records
    // provenance) — both fire on the same provider dispatch, so this is race-free even
    // though the editor immediately clears the provider.
    ref.listen<ClubEditRequest?>(pendingClubEditProvider, (_, next) {
      if (next != null) _select(_editor);
    });
    // Profile → editor: the Private tab (local "My Drawings") asks to open or start a drawing.
    ref.listen<LocalLibraryRequest?>(pendingLocalLibraryProvider, (_, next) {
      if (next != null) _select(_editor);
    });
    // The Club's Contribute button surfaces the editor; the editor's ☰ → Club returns here.
    ref.listen<int>(openEditorProvider, (_, _) => _select(_editor));
    ref.listen<int>(openClubProvider, (_, _) => _select(_club));

    // No pillar-switching chrome — only the active pillar is mounted (each pillar owns its
    // own Scaffold). Keeping both Scaffolds mounted at once crashes the Windows AX bridge.
    //
    // The Club is the app's base screen. When the editor pillar is active, intercept the
    // Android system back so it returns to the Club instead of exiting the app — on the second
    // back of a pair, see [_backFromEditor]. (Sub-routes
    // pushed on top of the shell — dialogs, pickers, profile pages — pop normally first; this
    // only fires once the editor is at its root with nothing else to pop.)
    final inEditor = _index == _editor;
    return PopScope(
      canPop: !inEditor,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && inEditor) _backFromEditor();
      },
      child: inEditor ? widget.editorPillar : widget.clubPillar,
    );
  }
}
