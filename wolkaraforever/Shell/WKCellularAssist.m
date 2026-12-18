#import "WKCellularAssist.h"

// Only this bit survives process termination. A stale bit authorizes a
// reminder, never an automatic change to the user's current data setting.
static NSString *const PendingKey=@"WolkaraForever.CellularAssist.CheckData";

@interface WKCellularAssist ()
@property(nonatomic, strong) NSUserDefaults *defaults;
@property(nonatomic, copy) NSString *scheme;
@property(nonatomic, copy) WKShortcutOpener open;
@property(nonatomic, copy) NSString *nonce;
@property(nonatomic, readwrite) WKCellularPhase phase;
@property(nonatomic) BOOL finished;
@property(nonatomic) NSUInteger timeoutGeneration;
@end

@implementation WKCellularAssist
- (instancetype)initWithDefaults:(NSUserDefaults *)defaults bundleID:(NSString *)bundleID
                            open:(WKShortcutOpener)open {
    if ((self=[super init])) {
        _defaults=defaults;
        _scheme=[@"wolkara-" stringByAppendingString:bundleID.lowercaseString];
        _open=[open copy];
    }
    return self;
}
+ (BOOL)needsReminder:(NSUserDefaults *)defaults { return [defaults boolForKey:PendingKey]; }
+ (void)acknowledgeReminder:(NSUserDefaults *)defaults { [defaults removeObjectForKey:PendingKey]; }

- (void)tryWhileWaiting:(BOOL)waiting satisfied:(BOOL)satisfied cellular:(BOOL)cellular
                   wifi:(BOOL)wifi ethernet:(BOOL)ethernet {
    if (_phase!=WKCellularIdle || _finished || !_sceneActive || !waiting || !satisfied ||
        !cellular || wifi || ethernet || ![_defaults boolForKey:WKCellularAssistEnabledKey] ||
        [WKCellularAssist needsReminder:_defaults]) return;
    [_defaults setBool:YES forKey:PendingKey];
    [self runShortcut:WKCellularTurningOff];
}

- (void)setSceneActive:(BOOL)active {
    if (_sceneActive==active) return;
    _sceneActive=active;
    if (!active) return;
    // sceneDidBecomeActive can precede openURLContexts. Give the callback
    // time to arrive even if the app was suspended past the original timer.
    if (_nonce) [self expireAfter:3];
    if (_finished) [self finishPreparation];
}

- (void)expireAfter:(NSTimeInterval)seconds {
    NSUInteger generation=++_timeoutGeneration;
    __weak WKCellularAssist *weakSelf=self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(seconds*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
        WKCellularAssist *assist=weakSelf;
        if (assist.isSceneActive && assist.nonce && assist.timeoutGeneration==generation)
            [assist complete:NO uncertain:YES];
    });
}

- (void)runShortcut:(WKCellularPhase)phase {
    _phase=phase;
    NSString *nonce=NSUUID.UUID.UUIDString;
    self.nonce=nonce;
    NSString *name=phase==WKCellularTurningOff ? @"Wolkara Off" : @"Wolkara On";
    NSURLComponents *request=[NSURLComponents componentsWithString:@"shortcuts://x-callback-url/run-shortcut"];
    NSMutableArray *items=[NSMutableArray arrayWithObject:[NSURLQueryItem queryItemWithName:@"name" value:name]];
    for (NSString *result in @[@"success",@"cancel",@"error"]) {
        NSString *callback=[NSString stringWithFormat:@"%@://cellular/%@/%@",_scheme,nonce,result];
        [items addObject:[NSURLQueryItem queryItemWithName:[@"x-" stringByAppendingString:result] value:callback]];
    }
    request.queryItems=items;
    if (_changed) _changed();
    [self expireAfter:20];
    __weak WKCellularAssist *weakSelf=self;
    _open(request.URL,^(BOOL dispatched) {
        WKCellularAssist *assist=weakSelf;
        // Dispatch success only means iOS found an app to open.
        if (!dispatched && [nonce isEqual:assist.nonce]) [assist complete:NO uncertain:NO];
    });
}

- (BOOL)handleCallback:(NSURL *)url {
    if (!_nonce || ![url.scheme.lowercaseString isEqual:_scheme] || ![url.host isEqual:@"cellular"] ||
        url.port || url.user || url.password || url.fragment) return NO;
    // Ignore any Shortcuts output or error description. Neither is logged.
    NSString *path=[NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO].percentEncodedPath;
    for (NSString *result in @[@"success",@"cancel",@"error"]) {
        if (![path isEqual:[NSString stringWithFormat:@"/%@/%@",_nonce,result]]) continue;
        [self complete:[result isEqual:@"success"] uncertain:NO];
        return YES;
    }
    return NO;
}

- (void)complete:(BOOL)success uncertain:(BOOL)uncertain {
    self.nonce=nil;
    if (_phase==WKCellularTurningOff) {
        _phase=success ? WKCellularOff : WKCellularManual;
        if (!success && !uncertain) [WKCellularAssist acknowledgeReminder:_defaults];
    } else {
        _phase=success ? WKCellularRestored : WKCellularCheckData;
        if (success) [WKCellularAssist acknowledgeReminder:_defaults];
    }
    WKCellularPhase before=_phase;
    if (_finished) [self finishPreparation];
    if (_phase==before && _changed) _changed();
}

- (BOOL)waitingForReturn {
    return _phase==WKCellularOff || _phase==WKCellularTurningOn ||
        (!_sceneActive && (_phase==WKCellularRestored || _phase==WKCellularCheckData));
}

- (void)endRestoreWait {
    if (_finished && (_phase==WKCellularTurningOn || _phase==WKCellularOff)) {
        self.nonce=nil;
        _phase=WKCellularCheckData;
        if (_changed) _changed();
    }
}

- (void)finishPreparation {
    _finished=YES;
    if (_phase==WKCellularOff && _sceneActive) [self runShortcut:WKCellularTurningOn];
    if (_phase==WKCellularManual && [WKCellularAssist needsReminder:_defaults]) {
        _phase=WKCellularCheckData;
        if (_changed) _changed();
    }
}
@end
