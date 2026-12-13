//
//  HDWallet.m
//  HotSkin
//

#import "HDWallet.h"
#import "Hotd0gShim.h"

#import <sys/stat.h>
#import <unistd.h>

NSString *const HDWalletCardsPath = @"/private/var/mobile/Library/Passes/Cards";

static NSString *const kCarrierDefaultsKey = @"HSCarrierBookmark.v1";
static NSString *const kCacheLeaves[] = {@"FrontFace", @"Preview", @"PlaceHolder"};
static const NSUInteger kCacheLeafCount = 3;
static const NSUInteger kPreviewByteCap = 6 * 1024 * 1024;

static NSError *HDError(HDWalletError code, NSString *message) {
    return [NSError errorWithDomain:@"HDWallet" code:code
                           userInfo:@{NSLocalizedDescriptionKey: message ?: @"unknown error"}];
}

static void *kQueueKey = &kQueueKey;

@interface HDWallet ()
@property (nonatomic, readwrite) HDWalletState state;
@property (nonatomic, copy, readwrite) NSString *stateText;
@property (nonatomic, copy, nullable) void (^logHandler)(NSString *line);
@property (nonatomic) BOOL connected;
@property (nonatomic, copy, nullable) NSString *serviceError;
@end

@implementation HDWallet {
    NSRecursiveLock *_lock;
}

+ (instancetype)shared {
    static HDWallet *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [HDWallet new]; });
    return shared;
}

- (instancetype)init {
    if ((self = [super init])) {
        _lock = [NSRecursiveLock new];
        _state = HDWalletStateIdle;
        _stateText = @"not started";

        __weak HDWallet *weakSelf = self;
        hd_set_logger(^(NSString *line) {
            HDWallet *strongSelf = weakSelf;
            if (!strongSelf) return;
            void (^handler)(NSString *) = strongSelf.logHandler;
            if (handler) handler(line ?: @"");
        });
    }
    return self;
}

// Careful: this selector is also the setter of the `logHandler` property, so it must
// write the ivar. `self.logHandler = handler` would call this very method again and
// overflow the stack on the first call.
- (void)setLogHandler:(void (^)(NSString *))handler {
    [self lock];
    _logHandler = [handler copy];
    [self unlock];
}

#pragma mark - locking

- (void)lock { [_lock lock]; }
- (void)unlock { [_lock unlock]; }

- (void)setState:(HDWalletState)state text:(NSString *)text {
    self.state = state;
    self.stateText = text ?: @"";
    HDWallet *self_ = self;
    void (^handler)(NSString *) = self_.logHandler;
    if (handler) handler([NSString stringWithFormat:@"[state] %@", self_.stateText]);
}

#pragma mark - carrier

- (BOOL)hasCarrier {
    return hd_has_carrier();
}

- (BOOL)installCarrierFromURL:(NSURL *)url error:(NSError **)error {
    if (!url.isFileURL) {
        if (error) *error = HDError(HDWalletErrorCarrier, @"the picker returned a non-file URL");
        return NO;
    }
    // Reading the bookmark while the scope is held is what makes iOS fill in the
    // FileProvider record; without the scope the bookmark can come back path-only.
    BOOL scoped = [url startAccessingSecurityScopedResource];
    NSError *bmError = nil;
    NSData *bookmark = [url bookmarkDataWithOptions:0
                     includingResourceValuesForKeys:nil
                                      relativeToURL:nil
                                              error:&bmError];
    if (scoped) [url stopAccessingSecurityScopedResource];

    if (!bookmark.length) {
        if (error) *error = HDError(HDWalletErrorCarrier,
            [NSString stringWithFormat:@"could not bookmark that folder: %@",
             bmError.localizedDescription ?: @"no data"]);
        return NO;
    }
    if (!hd_set_carrier_bookmark(bookmark)) {
        if (error) *error = HDError(HDWalletErrorCarrier,
            @"that folder is not owned by a FileProvider — pick a folder in On My iPhone");
        return NO;
    }
    [[NSUserDefaults standardUserDefaults] setObject:bookmark forKey:kCarrierDefaultsKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
    [self lock];
    [self setState:HDWalletStateIdle text:@"carrier stored"];
    [self unlock];
    return YES;
}

- (BOOL)restoreCarrier {
    NSData *bookmark = [[NSUserDefaults standardUserDefaults] dataForKey:kCarrierDefaultsKey];
    if (!bookmark.length) return NO;
    return hd_set_carrier_bookmark(bookmark);
}

#pragma mark - connection

/// The XPC round trip the shim needs. Cached: the daemon keeps the connection alive, and
/// reconnecting on every folder costs more than it fixes.
- (BOOL)connectLocked:(NSError **)error {
    if (self.connected) return YES;
    NSDictionary *r = hd_connect();
    if ([r[@"ok"] boolValue]) {
        self.connected = YES;
        self.serviceError = nil;
        return YES;
    }
    NSString *text = r[@"error"] ?: r[@"control"] ?: @"the Shortcuts service did not answer";
    self.connected = NO;
    self.serviceError = text;
    [self setState:HDWalletStateServiceUnavailable text:text];
    if (error) {
        *error = HDError(HDWalletErrorService,
            [NSString stringWithFormat:@"Siri Shortcuts service unavailable: %@", text]);
    }
    return NO;
}

- (BOOL)prepare:(NSError **)error {
    [self lock];
    @try {
        if (!hd_has_carrier()) {
            [self setState:HDWalletStateNeedsCarrier
                      text:@"pick a folder in On My iPhone first"];
            if (error) {
                *error = HDError(HDWalletErrorCarrier,
                    @"no FileProvider carrier: choose a folder in On My iPhone");
            }
            return NO;
        }
        if (![self connectLocked:error]) return NO;

        // Prove the route end to end on the folder we actually need, then hand the
        // extension straight back.
        NSDictionary *grant = hd_direct_grant(HDWalletCardsPath);
        int64_t handle = [grant[@"handle"] longLongValue];
        BOOL ok = [grant[@"ok"] boolValue] && handle > 0;
        hd_release_extension(handle);
        if (!ok) {
            NSString *detail = grant[@"error"] ?: grant[@"state"] ?: @"refused";
            [self setState:HDWalletStateNoAccess text:detail];
            if (error) {
                *error = HDError(HDWalletErrorAccess,
                    [NSString stringWithFormat:@"no access to Passes/Cards: %@", detail]);
            }
            return NO;
        }
        [self setState:HDWalletStateReady text:@"access to Passes/Cards confirmed"];
        return YES;
    } @finally {
        [self unlock];
    }
}

- (void)reset {
    [self lock];
    self.connected = NO;
    self.serviceError = nil;
    hd_clear_carrier();
    [self restoreCarrier];
    [self unlock];
}

#pragma mark - listing

static NSData *ReadCapped(NSString *path) {
    NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfItemAtPath:path error:nil];
    NSNumber *size = attrs[NSFileSize];
    if (!size || size.unsignedLongLongValue == 0 || size.unsignedLongLongValue > kPreviewByteCap) return nil;
    return [NSData dataWithContentsOfFile:path
                                  options:NSDataReadingMappedIfSafe
                                    error:nil];
}

- (NSArray<HDWalletCard *> *)cards:(NSError **)error {
    [self lock];
    @try {
        if (![self prepare:error]) return @[];

        NSDictionary *grant = hd_direct_grant(HDWalletCardsPath);
        int64_t handle = [grant[@"handle"] longLongValue];
        if (![grant[@"ok"] boolValue] || handle <= 0) {
            hd_release_extension(handle);
            if (error) {
                *error = HDError(HDWalletErrorAccess,
                    [NSString stringWithFormat:@"could not open Passes/Cards: %@",
                     grant[@"error"] ?: @"refused"]);
            }
            return @[];
        }

        NSMutableArray<HDWalletCard *> *cards = [NSMutableArray array];
        @try {
            NSDictionary *listing = hd_list(HDWalletCardsPath);
            if (![listing[@"ok"] boolValue]) {
                if (error) {
                    *error = HDError(HDWalletErrorIO,
                        [NSString stringWithFormat:@"listing Passes/Cards failed (errno %@)",
                         listing[@"errnoValue"] ?: @"?"]);
                }
                return @[];
            }
            NSFileManager *fm = [NSFileManager defaultManager];
            for (NSDictionary *entry in listing[@"entries"] ?: @[]) {
                if (![entry[@"isDir"] boolValue]) continue;
                NSString *name = entry[@"name"];
                if (![name hasSuffix:@".pkpass"]) continue;

                HDWalletCard *card = [HDWalletCard new];
                card.identifier = [name stringByDeletingPathExtension];
                card.path = entry[@"path"];
                double mtime = [entry[@"mtime"] doubleValue];
                if (mtime > 0) card.modified = [NSDate dateWithTimeIntervalSince1970:mtime];

                // The cached face the user currently sees, if this card ever rendered one.
                for (NSString *leaf in @[@"cardBackgroundCombined@2x.png",
                                         @"cardBackgroundCombined@3x.png",
                                         @"background@2x.png",
                                         @"background@3x.png"]) {
                    NSData *png = ReadCapped([card.path stringByAppendingPathComponent:leaf]);
                    if (png.length) { card.preview = png; break; }
                }

                NSString *base = [HDWalletCardsPath stringByAppendingPathComponent:card.identifier];
                card.hasCache = [fm fileExistsAtPath:[base stringByAppendingPathExtension:@"cache"]]
                             || [fm fileExistsAtPath:[base stringByAppendingPathExtension:@"pkcache"]];
                [cards addObject:card];
            }
        } @finally {
            hd_release_extension(handle);
        }

        [cards sortUsingComparator:^NSComparisonResult(HDWalletCard *a, HDWalletCard *b) {
            NSDate *da = a.modified ?: [NSDate distantPast];
            NSDate *db = b.modified ?: [NSDate distantPast];
            return [db compare:da];
        }];
        [self setState:HDWalletStateReady
                  text:[NSString stringWithFormat:@"%lu card(s) found", (unsigned long)cards.count]];
        return cards;
    } @finally {
        [self unlock];
    }
}

#pragma mark - writing

/// Replace one file, keeping the mode and the data-protection class the pass already had:
/// passd reads these files on behalf of the system and must still be allowed to.
static BOOL ReplaceFile(NSString *path, NSData *data, NSString **failure) {
    NSFileManager *fm = [NSFileManager defaultManager];
    mode_t mode = 0644;
    id protection = nil;

    NSDictionary *old = [fm attributesOfItemAtPath:path error:nil];
    if (old) {
        NSNumber *bits = old[NSFilePosixPermissions];
        if (bits) mode = (mode_t)bits.unsignedShortValue;
        protection = old[NSFileProtectionKey];
    }

    NSError *writeError = nil;
    if (![data writeToFile:path options:NSDataWritingAtomic error:&writeError]) {
        if (failure) {
            *failure = [NSString stringWithFormat:@"%@: %@",
                        path.lastPathComponent, writeError.localizedDescription ?: @"write failed"];
        }
        return NO;
    }

    if (chmod(path.fileSystemRepresentation, mode) != 0) {
        // Not fatal: a pass that keeps its new bytes with different bits still renders.
    }
    if (protection) {
        [fm setAttributes:@{NSFileProtectionKey: protection} ofItemAtPath:path error:nil];
    }
    return YES;
}

/// AirCard's invalidation trick: the render cache next to the pass holds the face Wallet
/// shows. Writing junk over the leaves makes the cache unusable, so passd redraws from
/// the .pkpass instead of serving the old picture.
- (NSUInteger)invalidateLocked:(NSString *)identifier {
    NSUInteger poisoned = 0;
    NSMutableData *junk = [[NSMutableData alloc] initWithBytes:"corrupted" length:9];
    for (NSString *ext in @[@"cache", @"pkcache"]) {
        NSString *dir = [[HDWalletCardsPath stringByAppendingPathComponent:identifier]
                         stringByAppendingPathExtension:ext];
        NSDictionary *grant = hd_direct_grant(dir);
        int64_t handle = [grant[@"handle"] longLongValue];
        if (![grant[@"ok"] boolValue] || handle <= 0) {
            hd_release_extension(handle);
            continue;   // that cache flavour does not exist on this iOS build
        }
        @try {
            NSString *failure = nil;
            for (NSUInteger i = 0; i < kCacheLeafCount; i++) {
                NSString *leaf = [dir stringByAppendingPathComponent:kCacheLeaves[i]];
                struct stat st;
                if (lstat(leaf.fileSystemRepresentation, &st) != 0 || !S_ISREG(st.st_mode)) continue;
                if (ReplaceFile(leaf, junk, &failure)) poisoned++;
            }
        } @finally {
            hd_release_extension(handle);
        }
    }
    return poisoned;
}

- (BOOL)applySkins:(NSDictionary<NSString *, NSData *> *)skins
            toCard:(NSString *)identifier
   invalidateCache:(BOOL)invalidate
             error:(NSError **)error {
    [self lock];
    @try {
        if (!skins.count) {
            if (error) *error = HDError(HDWalletErrorIO, @"no skin files to write");
            return NO;
        }
        if (!identifier.length) {
            if (error) *error = HDError(HDWalletErrorIO, @"empty card identifier");
            return NO;
        }
        if (![self prepare:error]) return NO;

        NSString *passDir = [[HDWalletCardsPath stringByAppendingPathComponent:identifier]
                             stringByAppendingPathExtension:@"pkpass"];
        NSDictionary *grant = hd_direct_grant(passDir);
        int64_t handle = [grant[@"handle"] longLongValue];
        if (![grant[@"ok"] boolValue] || handle <= 0) {
            hd_release_extension(handle);
            if (error) {
                *error = HDError(HDWalletErrorAccess,
                    [NSString stringWithFormat:@"could not open %@.pkpass: %@",
                     identifier, grant[@"error"] ?: @"refused"]);
            }
            return NO;
        }

        NSMutableArray<NSString *> *failures = [NSMutableArray array];
        BOOL dirIsDir = NO;
        if (![[NSFileManager defaultManager] fileExistsAtPath:passDir isDirectory:&dirIsDir] || !dirIsDir) {
            hd_release_extension(handle);
            if (error) {
                *error = HDError(HDWalletErrorIO,
                    [NSString stringWithFormat:@"%@.pkpass is not a folder", identifier]);
            }
            return NO;
        }

        @try {
            for (NSString *name in skins.allKeys) {
                // Only plain file names: a name with a slash would write outside the pass.
                if ([name containsString:@"/"] || [name isEqualToString:@"."] || [name isEqualToString:@".."]) {
                    [failures addObject:[NSString stringWithFormat:@"%@: rejected file name", name]];
                    continue;
                }
                NSString *target = [passDir stringByAppendingPathComponent:name];
                NSString *failure = nil;
                if (!ReplaceFile(target, skins[name], &failure)) {
                    [failures addObject:failure ?: name];
                }
            }
        } @finally {
            hd_release_extension(handle);
        }

        if (failures.count) {
            if (error) {
                *error = HDError(HDWalletErrorIO,
                    [NSString stringWithFormat:@"%lu file(s) could not be written: %@",
                     (unsigned long)failures.count, [failures componentsJoinedByString:@"; "]]);
            }
            return NO;
        }

        if (invalidate) {
            NSUInteger poisoned = [self invalidateLocked:identifier];
            [self logLine:[NSString stringWithFormat:@"cache: %lu leaf file(s) invalidated for %@",
                           (unsigned long)poisoned, identifier]];
        }
        [self setState:HDWalletStateReady
                  text:[NSString stringWithFormat:@"skins applied to %@", identifier]];
        return YES;
    } @finally {
        [self unlock];
    }
}

- (void)logLine:(NSString *)line {
    void (^handler)(NSString *) = self.logHandler;
    if (handler) handler(line);
}

@end

#pragma mark - card

@implementation HDWalletCard
- (NSString *)description {
    return [NSString stringWithFormat:@"<HDWalletCard %@ cache=%d preview=%lu B>",
            self.identifier, self.hasCache, (unsigned long)self.preview.length];
}
@end
