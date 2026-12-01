/// The testing library of `dart_craft`: a stand-in for the native side of the bridge, so that a test of a package built
/// on `dart_craft`, or of an app, starts an engine against it, says what each call answers and reads what was called.
///
/// It is for tests, and `dart_craft.dart` does not export it. It depends on no test framework: a test hands it what it
/// needs of its own binding ([StandInHost.install]).
library;

export 'src/testing/stand_in_host.dart'
    show
        FrameCall,
        HeldEngine,
        HeldJob,
        JobCall,
        McpCall,
        PreviewCreateCall,
        PreviewDrawn,
        PreviewFrameReport,
        PreviewMade,
        PreviewPlayCall,
        PreviewReport,
        PreviewShowCall,
        PreviewShownCall,
        PreviewStarted,
        PreviewStopCall,
        RequestCall,
        SetMockMessageHandler,
        StandInHost,
        StartCall;
