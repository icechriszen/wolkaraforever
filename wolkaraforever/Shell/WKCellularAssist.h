// Main-thread coordinator for a single Developer service launch. No UIKit or
// network access here, so callback ordering and interrupted runs can be tested.
#import <Foundation/Foundation.h>

#define WKCellularAssistEnabledKey @"WolkaraForever.CellularAssist.Enabled"

typedef NS_ENUM(NSInteger, WKCellularPhase) {
    WKCellularIdle,
    WKCellularTurningOff,
    WKCellularOff,
    WKCellularManual,
    WKCellularTurningOn,
    WKCellularRestored,
    WKCellularCheckData,
};

typedef void (^WKShortcutOpener)(NSURL *url, void (^completion)(BOOL dispatched));

@interface WKCellularAssist : NSObject
@property(nonatomic, readonly) WKCellularPhase phase;
@property(nonatomic, getter=isSceneActive) BOOL sceneActive;
@property(nonatomic, copy) void (^changed)(void);
- (instancetype)initWithDefaults:(NSUserDefaults *)defaults bundleID:(NSString *)bundleID
                            open:(WKShortcutOpener)open;
- (void)tryWhileWaiting:(BOOL)waiting satisfied:(BOOL)satisfied cellular:(BOOL)cellular
                   wifi:(BOOL)wifi ethernet:(BOOL)ethernet;
- (BOOL)handleCallback:(NSURL *)url;
// Both successful preparation and early termination must call this. Idempotent.
- (void)finishPreparation;
// The loader can only defer game startup for a bounded time.
- (BOOL)waitingForReturn;
- (void)endRestoreWait;
+ (BOOL)needsReminder:(NSUserDefaults *)defaults;
+ (void)acknowledgeReminder:(NSUserDefaults *)defaults;
@end
