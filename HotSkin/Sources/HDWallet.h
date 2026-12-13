//
//  HDWallet.h
//  HotSkin
//
//  The Wallet side of the hotd0g port: find the cards on this device, read what they
//  look like now, and replace their artwork. Everything here runs on the device —
//  no pairing file, no tunnel, no computer.
//
//  Access model: hotd0g mints a sandbox extension for one folder at a time. The folder
//  is granted, used, and released again inside each call, so a run over twenty cards
//  never piles up twenty live extensions.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// /private/var/mobile/Library/Passes/Cards — where Wallet keeps every card it has
/// ever rendered. Not /var/mobile: hotd0g's routes work on the /private spelling only.
extern NSString *const HDWalletCardsPath;

typedef NS_ENUM(NSInteger, HDWalletState) {
    HDWalletStateIdle = 0,
    HDWalletStateNeedsCarrier,        // no FileProvider bookmark picked yet
    HDWalletStateServiceUnavailable,  // siriactionsd refused or did not answer
    HDWalletStateNoAccess,            // the grant was refused for Passes/Cards
    HDWalletStateReady,               // cards were listed at least once
};

typedef NS_ENUM(NSInteger, HDWalletError) {
    HDWalletErrorCarrier = 1,
    HDWalletErrorService = 2,
    HDWalletErrorAccess = 3,
    HDWalletErrorIO = 4,
};

/// One card as it exists on disk.
@interface HDWalletCard : NSObject
/// The `.pkpass` folder name without the extension. This is the pass identifier.
@property (nonatomic, copy) NSString *identifier;
@property (nonatomic, copy) NSString *path;
/// The 1536x969 PNG currently in use, if it could be read. Nil when the card has none.
@property (nonatomic, strong, nullable) NSData *preview;
@property (nonatomic, strong, nullable) NSDate *modified;
@property (nonatomic) BOOL hasCache;
@end

@interface HDWallet : NSObject

+ (instancetype)shared;

@property (nonatomic, readonly) HDWalletState state;
@property (nonatomic, copy, readonly) NSString *stateText;

/// Receives the shim's own log lines (XPC replies, grant results, errno). Called on a
/// background queue; hop to the main queue before touching UI.
- (void)setLogHandler:(nullable void (^)(NSString *line))handler;

/// Stores the bookmark of a folder the user picked in the Files UI and remembers that
/// it parsed into a usable FileProvider carrier. Returns NO when the folder was not
/// owned by a FileProvider (then nothing is stored).
- (BOOL)installCarrierFromURL:(NSURL *)url error:(NSError **)error;

/// Re-loads the carrier remembered from a previous launch. Returns NO when there is none.
- (BOOL)restoreCarrier;

- (BOOL)hasCarrier;

/// Connects to siriactionsd and proves the route works by opening Passes/Cards.
/// Blocks: call it off the main thread.
- (BOOL)prepare:(NSError **)error;

/// The cards on this device, newest first, with a thumbnail of the current artwork.
/// Blocks: call it off the main thread.
- (nullable NSArray<HDWalletCard *> *)cards:(NSError **)error;

/// Replace the artwork of one card. `skins` maps file names (cardBackgroundCombined@3x.png
/// and friends) to bytes. When `invalidate` is YES the render cache next to the pass is
/// poisoned so Wallet redraws instead of showing the old cached face.
/// Blocks: call it off the main thread.
- (BOOL)applySkins:(NSDictionary<NSString *, NSData *> *)skins
            toCard:(NSString *)identifier
   invalidateCache:(BOOL)invalidate
             error:(NSError **)error;

/// Forget the connection cache so the next call connects again.
- (void)reset;

@end

NS_ASSUME_NONNULL_END
