// The build switch for Live layers and Effects (ADR 0064), unreleased work that lands on main
// in slices. It is on only in a build made with `-Live` (build.ps1, build_android.ps1), which
// passes `--dart-define=LIVE_LAYERS=true`; a store build never has it. With it off the editor
// shows none of the feature and the engine reads and writes the shipped `.mkpx` version (ADR
// 0065). The launch removes this file and every test of the constant.

/// Whether this build has Live layers and Effects.
const bool kLiveLayers = bool.fromEnvironment('LIVE_LAYERS');

/// Whether Live layers and Effects are on in this process: the build switch, which a test may
/// turn on before it mounts the editor (and must turn off again).
bool liveLayersOn = kLiveLayers;
