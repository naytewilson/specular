#import <Cocoa/Cocoa.h>
#import <FinderSync/FinderSync.h>

static NSString *const kSpecularIntentNotification = @"com.specular.app.intent";
static NSString *const kSpecularURLScheme = @"specular";

@interface SpecularFinderSync : FIFinderSync
@end

@implementation SpecularFinderSync

- (instancetype)init {
    self = [super init];
    if (self) {
        NSString *home = NSHomeDirectory();
        NSMutableSet<NSURL *> *roots = [NSMutableSet set];
        if (home.length > 0) {
            [roots addObject:[NSURL fileURLWithPath:[home stringByAppendingPathComponent:@"Desktop"] isDirectory:YES]];
            [roots addObject:[NSURL fileURLWithPath:[home stringByAppendingPathComponent:@"Documents"] isDirectory:YES]];
            [roots addObject:[NSURL fileURLWithPath:[home stringByAppendingPathComponent:@"Downloads"] isDirectory:YES]];
        }
        [FIFinderSyncController defaultController].directoryURLs = roots;
    }
    return self;
}

- (NSMenu *)menuForMenuKind:(FIMenuKind)menuKind {
    if (menuKind != FIMenuKindContextualMenuForItems &&
        menuKind != FIMenuKindToolbarItemMenu &&
        menuKind != FIMenuKindContextualMenuForContainer) {
        return nil;
    }

    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Specular"];

    NSMenuItem *stripItem = [[NSMenuItem alloc] initWithTitle:@"Strip Metadata"
                                                       action:@selector(handleStripMetadata:)
                                                keyEquivalent:@""];
    stripItem.target = self;
    [menu addItem:stripItem];

    NSMenuItem *ocrItem = [[NSMenuItem alloc] initWithTitle:@"OCR Extract Text"
                                                     action:@selector(handleOCRExtract:)
                                              keyEquivalent:@""];
    ocrItem.target = self;
    [menu addItem:ocrItem];

    NSMenuItem *redactItem = [[NSMenuItem alloc] initWithTitle:@"Redact PDF PII"
                                                        action:@selector(handleRedactPDF:)
                                                 keyEquivalent:@""];
    redactItem.target = self;
    [menu addItem:redactItem];

    NSMenuItem *shelfItem = [[NSMenuItem alloc] initWithTitle:@"Send to Spatial Shelf"
                                                       action:@selector(handleSendToShelf:)
                                                keyEquivalent:@""];
    shelfItem.target = self;
    [menu addItem:shelfItem];

    return menu;
}

- (NSArray<NSString *> *)selectedFilePaths {
    NSArray<NSURL *> *urls = [[FIFinderSyncController defaultController] selectedItemURLs];
    if (urls.count == 0) {
        NSURL *target = [[FIFinderSyncController defaultController] targetedURL];
        if (target != nil) {
            urls = @[target];
        }
    }
    NSMutableArray<NSString *> *paths = [NSMutableArray arrayWithCapacity:urls.count];
    for (NSURL *url in urls) {
        if (url.isFileURL && url.path.length > 0) {
            [paths addObject:url.path];
        }
    }
    return paths;
}

- (void)dispatchAction:(NSString *)actionId {
    NSArray<NSString *> *paths = [self selectedFilePaths];
    if (paths.count == 0) {
        return;
    }

    NSString *idemKey = [[NSUUID UUID] UUIDString];
    NSDictionary *payload = @{
        @"intent": @"run_action",
        @"action_id": actionId,
        @"paths": paths,
        @"idempotency_key": idemKey,
        @"source": @"finder_sync"
    };

    // Deliver via distributed notification without spawning any subprocess or network I/O.
    [[NSDistributedNotificationCenter defaultCenter]
        postNotificationName:kSpecularIntentNotification
                      object:nil
                    userInfo:payload
          deliverImmediately:YES];

    // Also route first selected path through the registered specular://intent URL scheme.
    NSURLComponents *components = [[NSURLComponents alloc] init];
    components.scheme = kSpecularURLScheme;
    components.host = @"intent";
    components.queryItems = @[
        [NSURLQueryItem queryItemWithName:@"action" value:actionId],
        [NSURLQueryItem queryItemWithName:@"path" value:paths.firstObject],
        [NSURLQueryItem queryItemWithName:@"idem_key" value:idemKey],
        [NSURLQueryItem queryItemWithName:@"source" value:@"finder_sync"]
    ];
    NSURL *intentURL = components.URL;
    if (intentURL != nil) {
        [[NSWorkspace sharedWorkspace] openURL:intentURL];
    }
}

- (IBAction)handleStripMetadata:(id)sender {
    (void)sender;
    [self dispatchAction:@"strip-metadata"];
}

- (IBAction)handleOCRExtract:(id)sender {
    (void)sender;
    [self dispatchAction:@"ocr-extract-text"];
}

- (IBAction)handleRedactPDF:(id)sender {
    (void)sender;
    [self dispatchAction:@"redact-pdf-pii"];
}

- (IBAction)handleSendToShelf:(id)sender {
    (void)sender;
    [self dispatchAction:@"send-to-shelf"];
}

@end
