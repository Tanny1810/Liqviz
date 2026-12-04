// Liqviz's optional queue extension to the vendored MediaRemote adapter.
// The original get/stream/transport entry points remain unchanged.
#import <Foundation/Foundation.h>
#import <objc/message.h>
#import "adapter/get.h"
#import "adapter/globals.h"
#import "utility/helpers.h"

static id queueValue(id object, NSString *key) {
    return [object respondsToSelector:NSSelectorFromString(key)] ? [object valueForKey:key] : nil;
}

static NSString *queueID(id value) {
    if ([value isKindOfClass:NSString.class]) return [value length] ? value : nil;
    if ([value isKindOfClass:NSNumber.class] && CFGetTypeID((__bridge CFTypeRef)value) != CFBooleanGetTypeID()) return [value stringValue];
    return nil;
}

static NSUInteger currentIndex(NSDictionary *snapshot, NSArray *items, int pid) {
    if (pid <= 0 || [snapshot[@"processIdentifier"] intValue] != pid) return NSNotFound;
    NSString *identifier = queueID(snapshot[@"contentItemIdentifier"]);
    if (!identifier) return NSNotFound;
    return [items indexOfObjectPassingTest:^BOOL(id item, NSUInteger index, BOOL *stop) {
        return [queueID(queueValue(item, @"identifier")) isEqual:identifier];
    }];
}

static NSDictionary *previewTrack(id item, BOOL repeating) {
    NSDictionary *info = queueValue(item, @"nowPlayingInfo");
    if (![info isKindOfClass:NSDictionary.class]) return nil;
    NSString *identifier = queueID(queueValue(item, @"identifier"));
    NSString *title = info[@"kMRMediaRemoteNowPlayingInfoTitle"];
    if (!identifier || ![title isKindOfClass:NSString.class] || !title.length) return nil;
    id playable = queueValue(queueValue(item, @"metadata"), @"playable");
    if ([playable isKindOfClass:NSNumber.class] && ![playable boolValue]) return nil;
    NSMutableDictionary *track = [@{@"id": identifier, @"title": title, @"repeating": @(repeating)} mutableCopy];
    id artist = info[@"kMRMediaRemoteNowPlayingInfoArtist"];
    if ([artist isKindOfClass:NSString.class]) track[@"artist"] = artist;
    id artwork = info[@"kMRMediaRemoteNowPlayingInfoArtworkData"];
    if (![artwork isKindOfClass:NSData.class]) artwork = queueValue(queueValue(item, @"artwork"), @"imageData");
    if ([artwork isKindOfClass:NSData.class] && [artwork length] <= 512 * 1024) track[@"artworkData"] = [artwork base64EncodedStringWithOptions:0];
    return track;
}

void adapter_get_queue(void) {
    @autoreleasepool {
        NSMutableDictionary *snapshot = [internal_get(NO) mutableCopy];
        if (!snapshot) { printOut(@"null"); return; }
        snapshot[@"upNext"] = NSNull.null;
        @try {
            Class requestClass = NSClassFromString(@"MRPlaybackQueueRequest");
            Class destinationClass = NSClassFromString(@"MRDestination");
            SEL makeRequest = NSSelectorFromString(@"defaultPlaybackQueueRequest");
            SEL localDestination = NSSelectorFromString(@"localDestination");
            SEL perform = NSSelectorFromString(@"performRequestForDestination:completion:");
            if ([requestClass respondsToSelector:makeRequest] && [destinationClass respondsToSelector:localDestination]) {
                id request = ((id (*)(id, SEL))objc_msgSend)(requestClass, makeRequest);
                id destination = ((id (*)(id, SEL))objc_msgSend)(destinationClass, localDestination);
                NSArray *setters = @[@"setLength:", @"setIncludeMetadata:", @"setArtworkWidth:", @"setArtworkHeight:"];
                BOOL supported = [request respondsToSelector:perform];
                for (NSString *setter in setters) supported = supported && [request respondsToSelector:NSSelectorFromString(setter)];
                if (supported) {
                    [request setValue:@3 forKey:@"length"];
                    [request setValue:@YES forKey:@"includeMetadata"];
                    [request setValue:@64.0 forKey:@"artworkWidth"];
                    [request setValue:@64.0 forKey:@"artworkHeight"];
                    dispatch_semaphore_t ready = dispatch_semaphore_create(0);
                    __block id received = nil;
                    void (^completion)(id, id) = ^(id queue, id error) {
                        if (!error) received = queue;
                        dispatch_semaphore_signal(ready);
                    };
                    ((void (*)(id, SEL, id, id))objc_msgSend)(request, perform, destination, completion);
                    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:1];
                    BOOL complete = NO;
                    while (!(complete = dispatch_semaphore_wait(ready, DISPATCH_TIME_NOW) == 0) && deadline.timeIntervalSinceNow > 0)
                        [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
                    if (complete && received) {
                        NSArray *items = queueValue(received, @"contentItems");
                        id client = queueValue(queueValue(received, @"resolvedPlayerPath"), @"client");
                        int pid = client && g_mediaRemote.nowPlayingClientGetProcessIdentifier ? g_mediaRemote.nowPlayingClientGetProcessIdentifier(client) : 0;
                        if ([items isKindOfClass:NSArray.class]) {
                            NSUInteger index = currentIndex(snapshot, items, pid);
                            // A track can advance while the queue request is in flight. Reconcile identities once.
                            if (index == NSNotFound) {
                                NSDictionary *fresh = internal_get(NO);
                                if (fresh) { snapshot = [fresh mutableCopy]; snapshot[@"upNext"] = NSNull.null; }
                                index = currentIndex(snapshot, items, pid);
                            }
                            if (index != NSNotFound) {
                                NSNumber *repeatMode = snapshot[@"repeatMode"];
                                for (NSDictionary *command in snapshot[@"supportedCommands"])
                                    if ([command[@"id"] intValue] == 7 && !repeatMode) repeatMode = command[@"options"][@"kMRMediaRemoteCommandInfoRepeatMode"];
                                BOOL repeating = repeatMode.intValue == 2;
                                NSUInteger nextIndex = repeating ? index : index + 1;
                                NSDictionary *next = nextIndex < items.count ? previewTrack(items[nextIndex], repeating) : nil;
                                snapshot[@"upNext"] = @{@"source": snapshot[@"bundleIdentifier"], @"currentID": queueID(snapshot[@"contentItemIdentifier"]), @"next": next ?: NSNull.null};
                            }
                        }
                    }
                }
            }
        } @catch (NSException *exception) {
            snapshot[@"upNext"] = NSNull.null;
        }
        printOut(serializeJsonDictionarySafe(snapshot, false));
    }
}
