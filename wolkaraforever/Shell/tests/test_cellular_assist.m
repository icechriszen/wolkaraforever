// macOS Foundation fixture. No actual Shortcuts or changes to data settings.
#import "WKCellularAssist.h"
#include <assert.h>

@interface WKCellularAssist (TestTimers)
- (void)expireAfter:(NSTimeInterval)seconds;
@end

static NSDictionary *Shortcut(NSURL *url,NSString *name) {
    assert([url.scheme isEqual:@"shortcuts"] && [url.host isEqual:@"x-callback-url"]);
    assert([url.path isEqual:@"/run-shortcut"]);
    NSMutableDictionary *items=[NSMutableDictionary dictionary];
    for (NSURLQueryItem *item in [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO].queryItems)
        items[item.name]=item.value;
    assert(items.count==4 && [items[@"name"] isEqual:name]);
    for (NSString *key in @[@"x-success",@"x-error",@"x-cancel"])
        assert([items[key] hasPrefix:@"wolkara-org.example.wow://cellular/"]);
    return items;
}

static void Try(WKCellularAssist *a) {
    [a tryWhileWaiting:YES satisfied:YES cellular:YES wifi:NO ethernet:NO];
}

int main(void) {
    @autoreleasepool {
        NSString *suite=NSUUID.UUID.UUIDString;
        NSUserDefaults *defaults=[[NSUserDefaults alloc] initWithSuiteName:suite];
        NSMutableArray<NSURL *> *sent=[NSMutableArray array];
        __block BOOL dispatchOK=YES;
        WKCellularAssist *(^make)(void)=^{
            WKCellularAssist *a=[[WKCellularAssist alloc] initWithDefaults:defaults bundleID:@"org.Example.WoW"
                open:^(NSURL *url,void (^reply)(BOOL)) {
                    [sent addObject:url];
                    reply(dispatchOK);
                }];
            a.sceneActive=YES;
            return a;
        };
        WKCellularAssist *a=make();
        Try(a); // disabled by default
        [defaults setBool:YES forKey:WKCellularAssistEnabledKey];
        [a tryWhileWaiting:NO satisfied:YES cellular:YES wifi:NO ethernet:NO];
        [a tryWhileWaiting:YES satisfied:NO cellular:YES wifi:NO ethernet:NO];
        [a tryWhileWaiting:YES satisfied:YES cellular:NO wifi:NO ethernet:NO];
        [a tryWhileWaiting:YES satisfied:YES cellular:YES wifi:YES ethernet:NO];
        [a tryWhileWaiting:YES satisfied:YES cellular:YES wifi:NO ethernet:YES];
        a.sceneActive=NO;
        Try(a);
        assert(!sent.count && ![WKCellularAssist needsReminder:defaults]);
        a.sceneActive=YES;
        Try(a);
        Try(a);
        assert(sent.count==1 && a.phase==WKCellularTurningOff && [WKCellularAssist needsReminder:defaults]);
        NSDictionary *off=Shortcut(sent.lastObject,@"Wolkara Off");
        NSURL *ok=[NSURL URLWithString:off[@"x-success"]];
        assert(![a handleCallback:[NSURL URLWithString:@"wolkara-org.example.wow://cellular/bad/success"]]);
        for (NSString *part in @[@"wolkara-org.example.wow",@"cellular",@"success"]) {
            NSString *bad=[off[@"x-success"] stringByReplacingOccurrencesOfString:part withString:@"invalid"];
            assert(![a handleCallback:[NSURL URLWithString:bad]]);
        }
        a.sceneActive=NO;
        assert([a handleCallback:[NSURL URLWithString:[off[@"x-success"] stringByAppendingString:@"?result=anything"]]]);
        assert(a.phase==WKCellularOff && ![a handleCallback:ok]);
        [a finishPreparation];
        assert(sent.count==1); // never launch a second shortcut while in background
        a.sceneActive=YES;
        [a finishPreparation];
        assert(sent.count==2 && a.phase==WKCellularTurningOn && ![a handleCallback:ok]);
        NSDictionary *on=Shortcut(sent.lastObject,@"Wolkara On");
        assert([a handleCallback:[NSURL URLWithString:on[@"x-success"]]]);
        assert(a.phase==WKCellularRestored && ![WKCellularAssist needsReminder:defaults]);
        [a finishPreparation];
        Try(a);
        assert(sent.count==2);

        // Missing app, cancellation and shortcut error leave manual retry available.
        for (NSString *key in @[@"unavailable",@"x-cancel",@"x-error"]) {
            dispatchOK=![key isEqual:@"unavailable"];
            a=make();
            Try(a);
            if (dispatchOK) {
                off=Shortcut(sent.lastObject,@"Wolkara Off");
                assert([a handleCallback:[NSURL URLWithString:off[key]]]);
            }
            NSUInteger count=sent.count;
            Try(a);
            [a finishPreparation];
            assert(a.phase==WKCellularManual && sent.count==count && ![WKCellularAssist needsReminder:defaults]);
        }

        // Early failure while returning from Off must still run On exactly once.
        a=make();
        Try(a);
        off=Shortcut(sent.lastObject,@"Wolkara Off");
        [a finishPreparation];
        assert([a handleCallback:[NSURL URLWithString:off[@"x-success"]]]);
        on=Shortcut(sent.lastObject,@"Wolkara On");
        a.sceneActive=NO;
        assert([a handleCallback:[NSURL URLWithString:on[@"x-error"]]]);
        assert(a.phase==WKCellularCheckData && [WKCellularAssist needsReminder:defaults] && a.waitingForReturn);
        a.sceneActive=YES;
        assert(!a.waitingForReturn);
        NSUInteger count=sent.count;
        a=make(); // simulated cold launch ignores stale callback and cannot toggle
        assert(![a handleCallback:[NSURL URLWithString:on[@"x-success"]]]);
        Try(a);
        assert(sent.count==count);
        [WKCellularAssist acknowledgeReminder:defaults];

        // The foreground grace period supersedes the old dispatch timer.
        Try(a);
        off=Shortcut(sent.lastObject,@"Wolkara Off");
        [a expireAfter:0];
        a.sceneActive=NO;
        a.sceneActive=YES;
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
        assert(a.phase==WKCellularTurningOff);
        assert([a handleCallback:[NSURL URLWithString:off[@"x-success"]]]);
        [a finishPreparation];
        on=Shortcut(sent.lastObject,@"Wolkara On");
        assert(a.waitingForReturn);
        [a endRestoreWait];
        assert(![a handleCallback:[NSURL URLWithString:on[@"x-success"]]]);
        assert(!a.waitingForReturn && a.phase==WKCellularCheckData && [WKCellularAssist needsReminder:defaults]);
        [WKCellularAssist acknowledgeReminder:defaults];

        // An unanswered request must not hang launch or accept a late URL.
        a=make();
        Try(a);
        off=Shortcut(sent.lastObject,@"Wolkara Off");
        [a expireAfter:0];
        NSDate *limit=[NSDate dateWithTimeIntervalSinceNow:1];
        while (a.phase==WKCellularTurningOff && limit.timeIntervalSinceNow>0)
            [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
        assert(a.phase==WKCellularManual && ![a handleCallback:[NSURL URLWithString:off[@"x-success"]]]);
        [a finishPreparation];
        assert(a.phase==WKCellularCheckData && [WKCellularAssist needsReminder:defaults]);
        [defaults removePersistentDomainForName:suite];
        puts("PASS cellular assist: opt-in, network gates, callbacks, interruptions, timeout and recovery");
    }
}
