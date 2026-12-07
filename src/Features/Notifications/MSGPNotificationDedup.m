#import "MSGPNotificationDedup.h"

// shortcut: English fallback only, add the device locale's string if a
// non-English phone still shows the stub.
BOOL MSGPNotificationIsStub(UNNotificationContent *content) {
    NSString *body = content.body;
    return body.length == 0 || [body isEqualToString:@"Sent a message."];
}

// A sender or thread can have multiple unread messages. Only collapse when
// both notifications carry the same explicit message ID.
static BOOL MSGPSameSource(UNNotificationContent *a, UNNotificationContent *b) {
    id first = a.userInfo[@"mid"];
    id second = b.userInfo[@"mid"];
    if (![first isKindOfClass:NSString.class] || ![second isKindOfClass:NSString.class]) return NO;
    if (![(NSString *)first length] || ![first isEqual:second]) return NO;
    if (a.threadIdentifier.length && b.threadIdentifier.length &&
        ![a.threadIdentifier isEqualToString:b.threadIdentifier]) return NO;
    return YES;
}

static void MSGPForEachSibling(UNUserNotificationCenter *center, UNNotificationContent *content,
                               NSString *identifier, void (^visit)(UNNotification *note, BOOL *stop)) {
    [center getDeliveredNotificationsWithCompletionHandler:^(NSArray<UNNotification *> *delivered) {
        BOOL stop = NO;
        for (UNNotification *note in delivered) {
            if ([note.request.identifier isEqualToString:identifier] ||
                !MSGPSameSource(content, note.request.content)) {
                continue;
            }
            visit(note, &stop);
            if (stop) {
                break;
            }
        }
        visit(nil, &stop);
    }];
}

void MSGPNotificationCollapse(UNUserNotificationCenter *center, UNNotificationContent *content,
                              NSString *identifier, void (^completion)(NSUInteger dropped)) {
    BOOL stub = MSGPNotificationIsStub(content);
    NSMutableArray<NSString *> *stale = [NSMutableArray array];
    MSGPForEachSibling(center, content, identifier, ^(UNNotification *note, BOOL *stop) {
        if (note) {
            BOOL otherStub = MSGPNotificationIsStub(note.request.content);
            if (!stub && otherStub) {
                [stale addObject:note.request.identifier];
            } else if (stub && !otherStub && ![stale containsObject:identifier]) {
                [stale addObject:identifier];
            }
            return;
        }
        if (stale.count) {
            [center removeDeliveredNotificationsWithIdentifiers:stale];
        }
        if (completion) {
            completion(stale.count);
        }
    });
}
