#import "TdLibModule.h"
#import <RNTdLibSpec/RNTdLibSpec.h>
#include "td/telegram/td_json_client.h"
#import <React/RCTBridge.h>
#import <React/RCTLog.h>

// Request timeout — reject promises that don't get a TDLib response.
static const NSTimeInterval kTdLibRequestTimeoutSeconds = 60.0;
// Passed as the timeout for requests TDLib may legitimately hold for a long
// time, such as a synchronous downloadFile of a large file.
static const NSTimeInterval kTdLibNoTimeout = 0;

// TDLib lets only one client open a database directory. A JS reload creates a
// new module instance while the old instance's client still holds td.binlog.
// The old instance registers its client as closing and sends close in
// -invalidate; the receive loop destroys it once TDLib reports
// authorizationStateClosed. New clients are created only after every
// registered client has closed (or its wait timed out).
static const int64_t kTdLibCloseTimeoutSeconds = 10;

// One dispatch group per closing client, entered once and left in -destroyClient.
static NSMutableSet<dispatch_group_t> *TdLibClosingClients(void) {
    static NSMutableSet<dispatch_group_t> *closing;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        closing = [NSMutableSet new];
    });
    return closing;
}

static void TdLibAwaitClosingClients(void) {
    NSMutableSet<dispatch_group_t> *closing = TdLibClosingClients();
    NSArray<dispatch_group_t> *pending;
    @synchronized (closing) {
        pending = closing.allObjects;
    }
    dispatch_time_t deadline = dispatch_time(DISPATCH_TIME_NOW, kTdLibCloseTimeoutSeconds * NSEC_PER_SEC);
    for (dispatch_group_t group in pending) {
        if (dispatch_group_wait(group, deadline) != 0) {
            RCTLogWarn(@"A previous TDLib client did not close in %lld s", kTdLibCloseTimeoutSeconds);
        }
        // Forget it either way so later starts do not wait for it again.
        @synchronized (closing) {
            [closing removeObject:group];
        }
    }
}

static NSString *TdLibAuthorizationStateType(NSDictionary *response) {
    if (![response[@"@type"] isEqual:@"updateAuthorizationState"]) return nil;
    NSDictionary *authState = response[@"authorization_state"];
    if (![authState isKindOfClass:[NSDictionary class]]) return nil;
    NSString *type = authState[@"@type"];
    return [type isKindOfClass:[NSString class]] ? type : nil;
}

static BOOL TdLibIsClosedUpdate(NSDictionary *response) {
    return [TdLibAuthorizationStateType(response) isEqualToString:@"authorizationStateClosed"];
}

// TDLib always ends in authorizationStateClosed after these states, so the
// client can no longer be used once one of them is seen.
static BOOL TdLibIsClosingState(NSString *state) {
    return [state isEqualToString:@"authorizationStateLoggingOut"] ||
           [state isEqualToString:@"authorizationStateClosing"] ||
           [state isEqualToString:@"authorizationStateClosed"];
}

static NSDictionary *TdLibParseJSON(NSString *json) {
    NSData *data = [json dataUsingEncoding:NSUTF8StringEncoding];
    if (!data) return nil;
    id object = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    return [object isKindOfClass:[NSDictionary class]] ? object : nil;
}

// Rejects with TDLib's numeric error code as a string and TDLib's message,
// the same way on every path, when the response is a TDLib error.
static BOOL TdLibRejectIfError(NSDictionary *response, RCTPromiseRejectBlock reject) {
    if (![response[@"@type"] isEqual:@"error"]) return NO;
    NSString *message = [response[@"message"] isKindOfClass:[NSString class]] ? response[@"message"] : @"Unknown TDLib error";
    NSString *code = [NSString stringWithFormat:@"%@", response[@"code"] ?: @"0"];
    if (reject) reject(code, message, nil);
    return YES;
}

// JS null/undefined arrive as nil or NSNull, and a nil value in an
// NSDictionary literal throws. These return nil for anything unusable.
static NSString *TdLibString(id value) {
    return [value isKindOfClass:[NSString class]] ? value : nil;
}

static NSString *TdLibNonEmptyString(id value) {
    NSString *string = TdLibString(value);
    return string.length > 0 ? string : nil;
}

// Same rule as Android's isBlank: whitespace-only counts as missing. The
// string itself is returned untrimmed.
static NSString *TdLibNonBlankString(id value) {
    NSString *string = TdLibString(value);
    NSString *trimmed = [string stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    return trimmed.length > 0 ? string : nil;
}

// Removes the @extra this module added to a request from TDLib's reply, so
// results look the same as on Android. TDLib appends @extra as the last field.
static NSString *TdLibStripExtra(NSString *json, NSString *extra) {
    NSString *field = [NSString stringWithFormat:@"\"@extra\":\"%@\"", extra];
    NSRange range = [json rangeOfString:[@"," stringByAppendingString:field] options:NSBackwardsSearch];
    if (range.location == NSNotFound) {
        range = [json rangeOfString:[field stringByAppendingString:@","]];
    }
    if (range.location == NSNotFound) {
        range = [json rangeOfString:field];
    }
    return range.location == NSNotFound ? json : [json stringByReplacingCharactersInRange:range withString:@""];
}

// Passed to -destroyClientForGeneration: to tear down whatever client exists.
static const NSUInteger kTdLibAnyGeneration = NSUIntegerMax;

static void TdLibRejectInvalidInput(RCTPromiseRejectBlock reject, NSString *message) {
    reject(@"INVALID_INPUT", message, nil);
}

// ==================== Option Helpers ====================

static BOOL TdLibIsMissing(id value) {
    return value == nil || value == (id)[NSNull null];
}

// JS booleans arrive as CFBoolean NSNumbers, JS numbers as other NSNumbers.
static BOOL TdLibIsBoolean(id value) {
    return [value isKindOfClass:[NSNumber class]] &&
        CFGetTypeID((__bridge CFTypeRef)value) == CFBooleanGetTypeID();
}

// Truncates to an int32 TDLib field, saturating instead of overflowing.
static int TdLibInt(double value) {
    if (value >= INT32_MAX) return INT32_MAX;
    if (value <= INT32_MIN) return INT32_MIN;
    return (int)value;
}

// The options object of a typed method. A missing one counts as {}; anything
// that is not an object rejects with INVALID_INPUT and returns nil.
static NSDictionary *TdLibOptions(id options, RCTPromiseRejectBlock reject) {
    if (TdLibIsMissing(options)) return @{};
    if ([options isKindOfClass:[NSDictionary class]]) return options;
    TdLibRejectInvalidInput(reject, @"options must be an object");
    return nil;
}

// Field readers. A missing, null or undefined field gives the default and
// unknown keys are ignored. A value of the wrong type rejects with
// INVALID_INPUT and returns NO. `prefix` names the field in the message,
// such as "options." or "items[0].".
static BOOL TdLibFieldNumber(NSDictionary *dict, NSString *prefix, NSString *key, double defaultValue,
                             double *out, RCTPromiseRejectBlock reject) {
    id value = dict[key];
    if (TdLibIsMissing(value)) {
        *out = defaultValue;
        return YES;
    }
    if (![value isKindOfClass:[NSNumber class]] || TdLibIsBoolean(value) || !isfinite([value doubleValue])) {
        TdLibRejectInvalidInput(reject, [NSString stringWithFormat:@"%@%@ must be a number", prefix, key]);
        return NO;
    }
    *out = [value doubleValue];
    return YES;
}

static BOOL TdLibFieldBool(NSDictionary *dict, NSString *prefix, NSString *key, BOOL defaultValue,
                           BOOL *out, RCTPromiseRejectBlock reject) {
    id value = dict[key];
    if (TdLibIsMissing(value)) {
        *out = defaultValue;
        return YES;
    }
    if (!TdLibIsBoolean(value)) {
        TdLibRejectInvalidInput(reject, [NSString stringWithFormat:@"%@%@ must be a boolean", prefix, key]);
        return NO;
    }
    *out = [value boolValue];
    return YES;
}

// Gives nil for a missing string field.
static BOOL TdLibFieldString(NSDictionary *dict, NSString *prefix, NSString *key,
                             NSString **out, RCTPromiseRejectBlock reject) {
    id value = dict[key];
    if (TdLibIsMissing(value)) {
        *out = nil;
        return YES;
    }
    if (![value isKindOfClass:[NSString class]]) {
        TdLibRejectInvalidInput(reject, [NSString stringWithFormat:@"%@%@ must be a string", prefix, key]);
        return NO;
    }
    *out = value;
    return YES;
}

// Readers for the options object of a typed method.
static BOOL TdLibOptionNumber(NSDictionary *options, NSString *key, double defaultValue,
                              double *out, RCTPromiseRejectBlock reject) {
    return TdLibFieldNumber(options, @"options.", key, defaultValue, out, reject);
}

static BOOL TdLibOptionBool(NSDictionary *options, NSString *key, BOOL defaultValue,
                            BOOL *out, RCTPromiseRejectBlock reject) {
    return TdLibFieldBool(options, @"options.", key, defaultValue, out, reject);
}

static BOOL TdLibOptionString(NSDictionary *options, NSString *key,
                              NSString **out, RCTPromiseRejectBlock reject) {
    return TdLibFieldString(options, @"options.", key, out, reject);
}

// Strict base64 for a TDLib bytes field, with the same rule as Android's
// TdLibJson bytes adapter: the standard or the URL-safe alphabet, padding
// optional but correct. Returns the standard padded form TDLib JSON reads,
// or nil if the string is not valid base64.
static NSString *TdLibNormalizedBase64(NSString *text) {
    static NSRegularExpression *standard;
    static NSRegularExpression *urlSafe;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        standard = [NSRegularExpression regularExpressionWithPattern:@"^[A-Za-z0-9+/]*={0,2}$" options:0 error:nil];
        urlSafe = [NSRegularExpression regularExpressionWithPattern:@"^[A-Za-z0-9_-]*={0,2}$" options:0 error:nil];
    });
    NSRange all = NSMakeRange(0, text.length);
    BOOL isUrlSafe = [urlSafe numberOfMatchesInString:text options:0 range:all] == 1;
    if (!isUrlSafe && [standard numberOfMatchesInString:text options:0 range:all] != 1) return nil;
    BOOL padded = [text hasSuffix:@"="];
    NSUInteger data = text.length - ([text hasSuffix:@"=="] ? 2 : padded ? 1 : 0);
    if ((padded && text.length % 4 != 0) || data % 4 == 1) return nil;
    NSMutableString *base64 = [[text substringToIndex:data] mutableCopy];
    if (isUrlSafe) {
        [base64 replaceOccurrencesOfString:@"-" withString:@"+" options:0 range:NSMakeRange(0, base64.length)];
        [base64 replaceOccurrencesOfString:@"_" withString:@"/" options:0 range:NSMakeRange(0, base64.length)];
    }
    while (base64.length % 4 != 0) [base64 appendString:@"="];
    NSData *bytes = [[NSData alloc] initWithBase64EncodedString:base64 options:0];
    return bytes ? [bytes base64EncodedStringWithOptions:0] : nil;
}

// ==================== TDLib Object Builders ====================

// Plain text without entities.
static NSDictionary *TdLibFormattedText(NSString *text) {
    return @{@"@type": @"formattedText", @"text": text};
}

static NSDictionary *TdLibLocalFile(NSString *path) {
    return @{@"@type": @"inputFileLocal", @"path": path};
}

// Accepts "photo", "Photo" or "searchMessagesFilterPhoto". nil if unknown.
static NSString *TdLibSearchMessagesFilterType(NSString *name) {
    static NSSet<NSString *> *filters;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        filters = [NSSet setWithArray:@[
            @"searchMessagesFilterEmpty",
            @"searchMessagesFilterAnimation",
            @"searchMessagesFilterAudio",
            @"searchMessagesFilterDocument",
            @"searchMessagesFilterPhoto",
            @"searchMessagesFilterPoll",
            @"searchMessagesFilterVideo",
            @"searchMessagesFilterVoiceNote",
            @"searchMessagesFilterPhotoAndVideo",
            @"searchMessagesFilterUrl",
            @"searchMessagesFilterChatPhoto",
            @"searchMessagesFilterVideoNote",
            @"searchMessagesFilterVoiceAndVideoNote",
            @"searchMessagesFilterMention",
            @"searchMessagesFilterUnreadMention",
            @"searchMessagesFilterUnreadReaction",
            @"searchMessagesFilterUnreadPollVote",
            @"searchMessagesFilterFailedToSend",
            @"searchMessagesFilterPinned"
        ]];
    });
    if (name.length == 0) return nil;
    NSString *type = name;
    if (![name hasPrefix:@"searchMessagesFilter"]) {
        NSString *first = [[name substringToIndex:1] uppercaseString];
        type = [@"searchMessagesFilter" stringByAppendingString:[first stringByAppendingString:[name substringFromIndex:1]]];
    }
    return [filters containsObject:type] ? type : nil;
}

static NSArray<NSString *> *TdLibChatActionNames(void) {
    return @[@"typing", @"recordingVideo", @"uploadingVideo", @"recordingVoiceNote",
             @"uploadingVoiceNote", @"uploadingPhoto", @"uploadingDocument",
             @"choosingSticker", @"choosingLocation", @"choosingContact", @"cancel"];
}

// Maps "typing" to chatActionTyping and so on. nil if unknown.
static NSDictionary *TdLibChatAction(NSString *name) {
    if (![TdLibChatActionNames() containsObject:name]) return nil;
    NSString *type = [@"chatAction" stringByAppendingString:
        [[[name substringToIndex:1] uppercaseString] stringByAppendingString:[name substringFromIndex:1]]];
    // The uploading actions carry a progress; this module always sends 0.
    if ([name hasPrefix:@"uploading"]) {
        return @{@"@type": type, @"progress": @0};
    }
    return @{@"@type": type};
}

// Colors TDLib accepts for a forum topic icon (CreateForumTopic javadoc).
static NSArray<NSNumber *> *TdLibForumTopicColors(void) {
    return @[@0x6FB9F0, @0xFFD67E, @0xCB86DB, @0x8EEE98, @0xFF93B2, @0xFB6F5F];
}

static NSArray<NSString *> *TdLibSupergroupMembersFilterNames(void) {
    return @[@"recent", @"contacts", @"administrators", @"search",
             @"restricted", @"banned", @"mention", @"bots"];
}

// Maps "recent" to supergroupMembersFilterRecent and so on. nil if unknown.
// The filters that search take `query`; mention gets no topic (topic_id null).
static NSDictionary *TdLibSupergroupMembersFilter(NSString *name, NSString *query) {
    if (![TdLibSupergroupMembersFilterNames() containsObject:name]) return nil;
    NSString *type = [@"supergroupMembersFilter" stringByAppendingString:
        [[[name substringToIndex:1] uppercaseString] stringByAppendingString:[name substringFromIndex:1]]];
    if ([@[@"recent", @"administrators", @"bots"] containsObject:name]) {
        return @{@"@type": type};
    }
    return @{@"@type": type, @"query": query ?: @""};
}

static NSArray<NSString *> *TdLibAlbumItemTypes(void) {
    return @[@"photo", @"video", @"document", @"audio"];
}

// Builds the InputMessageContent for one sendMessageAlbum item, the same way
// sendPhoto, sendVideo and sendDocument build theirs. Rejects with
// INVALID_INPUT and returns nil for a malformed item.
static NSDictionary *TdLibAlbumItemContent(id item, NSUInteger index, RCTPromiseRejectBlock reject) {
    NSString *prefix = [NSString stringWithFormat:@"items[%lu].", (unsigned long)index];
    if (![item isKindOfClass:[NSDictionary class]]) {
        TdLibRejectInvalidInput(reject, [NSString stringWithFormat:@"items[%lu] must be an object", (unsigned long)index]);
        return nil;
    }
    NSString *type = TdLibString(item[@"type"]);
    if (!type || ![TdLibAlbumItemTypes() containsObject:type]) {
        TdLibRejectInvalidInput(reject, [NSString stringWithFormat:@"%@type must be one of: %@", prefix,
                                         [TdLibAlbumItemTypes() componentsJoinedByString:@", "]]);
        return nil;
    }
    NSString *path = TdLibNonEmptyString(item[@"path"]);
    if (!path) {
        TdLibRejectInvalidInput(reject, [NSString stringWithFormat:@"%@path must be a non-empty string", prefix]);
        return nil;
    }
    NSString *caption;
    double width, height, duration;
    if (!TdLibFieldString(item, prefix, @"caption", &caption, reject) ||
        !TdLibFieldNumber(item, prefix, @"width", 0, &width, reject) ||
        !TdLibFieldNumber(item, prefix, @"height", 0, &height, reject) ||
        !TdLibFieldNumber(item, prefix, @"duration", 0, &duration, reject)) {
        return nil;
    }
    NSMutableDictionary *content;
    if ([type isEqualToString:@"photo"]) {
        content = [@{
            @"@type": @"inputMessagePhoto",
            @"photo": @{
                @"@type": @"inputPhoto",
                @"photo": TdLibLocalFile(path),
                @"width": @(TdLibInt(width)),
                @"height": @(TdLibInt(height))
            },
            @"has_spoiler": @NO
        } mutableCopy];
    } else if ([type isEqualToString:@"video"]) {
        content = [@{
            @"@type": @"inputMessageVideo",
            @"video": @{
                @"@type": @"inputVideo",
                @"video": TdLibLocalFile(path),
                @"duration": @(TdLibInt(duration)),
                @"width": @(TdLibInt(width)),
                @"height": @(TdLibInt(height)),
                @"supports_streaming": @NO
            },
            @"has_spoiler": @NO
        } mutableCopy];
    } else if ([type isEqualToString:@"document"]) {
        content = [@{
            @"@type": @"inputMessageDocument",
            @"document": @{
                @"@type": @"inputDocument",
                @"document": TdLibLocalFile(path),
                @"disable_content_type_detection": @NO
            }
        } mutableCopy];
    } else {
        content = [@{
            @"@type": @"inputMessageAudio",
            @"audio": @{
                @"@type": @"inputAudio",
                @"audio": TdLibLocalFile(path),
                @"duration": @(TdLibInt(duration)),
                @"title": @"",
                @"performer": @""
            }
        } mutableCopy];
    }
    if (caption.length > 0) {
        content[@"caption"] = TdLibFormattedText(caption);
    }
    return content;
}

// TdLibModule is a TurboModule (New Architecture only from 3.0.0 on). The
// protocol and the JSI class are generated by codegen from src/NativeTdLib.ts.
// Conformance is declared here rather than in TdLibModule.h so the public
// header stays plain Objective-C.
@interface TdLibModule () <NativeTdLibSpec>
@end

@implementation TdLibModule {
    void *_client;
    NSLock *_clientLock;
    // Serializes td_json_client_receive between the receive loop and the
    // low-level td_json_client_receive method.
    NSLock *_receiveLock;
    BOOL _hasListeners;
    BOOL _receiveLoopRunning;  // written under _clientLock
    BOOL _invalidated;         // written under _clientLock
    dispatch_group_t _closingGroup;  // guarded by _clientLock; set while the client is registered as closing
    // Guarded by _clientLock. Bumped for every new client so a receive loop
    // or a callback that belongs to an older client cannot act on a newer one.
    NSUInteger _clientGeneration;
    BOOL _clientStarted;  // guarded by _clientLock; setTdlibParameters succeeded for this client
    // Guarded by _clientLock. Non-nil while a startTdLib is in flight; later
    // startTdLib calls wait for the same result.
    NSMutableArray<RCTPromiseResolveBlock> *_startResolvers;
    NSMutableArray<RCTPromiseRejectBlock> *_startRejectors;
    NSUInteger _startGeneration;
    NSMutableDictionary<NSString *, RCTPromiseResolveBlock> *_pendingResolvers;
    NSMutableDictionary<NSString *, RCTPromiseRejectBlock> *_pendingRejectors;
    NSMutableDictionary<NSString *, NSDate *> *_pendingDeadlines;
    NSLock *_promiseLock;
    int _nextRequestId;
}

RCT_EXPORT_MODULE();

- (instancetype)init {
    self = [super init];
    if (self) {
        _pendingResolvers = [NSMutableDictionary new];
        _pendingRejectors = [NSMutableDictionary new];
        _pendingDeadlines = [NSMutableDictionary new];
        _promiseLock = [NSLock new];
        _clientLock = [NSLock new];
        _receiveLock = [NSLock new];
        _nextRequestId = 1;
    }
    return self;
}

- (void)dealloc {
    [self destroyClient];
}

+ (BOOL)requiresMainQueueSetup {
    return NO;
}

- (void)destroyClient {
    [self destroyClientForGeneration:kTdLibAnyGeneration];
}

// The only place that tears the client down. Detaching it, stopping the
// receive loop and taking the closing group happen under _clientLock, the same
// lock -invalidate holds, so -invalidate never sends to a destroyed client and
// every closing group is left exactly once. Does nothing when `generation`
// is not the current client, so a late caller cannot tear down a newer
// client. Pending requests are rejected CLIENT_CLOSED. Returns YES if a client
// was destroyed.
- (BOOL)destroyClientForGeneration:(NSUInteger)generation {
    // Lock order everywhere: _receiveLock, then _clientLock, then
    // _promiseLock. Holding _receiveLock means no td_json_client_receive is
    // using the client.
    [_receiveLock lock];
    [_clientLock lock];
    if (generation != kTdLibAnyGeneration && _clientGeneration != generation) {
        [_clientLock unlock];
        [_receiveLock unlock];
        return NO;
    }
    void *c = _client;
    _client = NULL;
    _receiveLoopRunning = NO;
    _clientStarted = NO;
    dispatch_group_t closingGroup = _closingGroup;
    _closingGroup = nil;
    // Take the pending promises while _clientLock is held. A request for the
    // next client registers only once that client exists, so none of its
    // promises can be in this set.
    [_promiseLock lock];
    NSArray<RCTPromiseRejectBlock> *rejectors = [_pendingRejectors allValues];
    [_pendingResolvers removeAllObjects];
    [_pendingRejectors removeAllObjects];
    [_pendingDeadlines removeAllObjects];
    [_promiseLock unlock];
    [_clientLock unlock];
    if (c) {
        td_json_client_destroy(c);
    }
    [_receiveLock unlock];
    if (closingGroup) {
        dispatch_group_leave(closingGroup);
        NSMutableSet<dispatch_group_t> *closing = TdLibClosingClients();
        @synchronized (closing) {
            [closing removeObject:closingGroup];
        }
    }
    for (RCTPromiseRejectBlock reject in rejectors) {
        reject(@"CLIENT_CLOSED", @"TDLib client was closed", nil);
    }
    return c != NULL;
}

// Registers the current client as closing, so new clients (startTdLib,
// td_json_client_create) wait until -destroyClient runs for it. Call with
// _clientLock held. Safe to call more than once.
- (void)markClientClosingLocked {
    if (_client == NULL || _closingGroup != nil) return;
    dispatch_group_t group = dispatch_group_create();
    dispatch_group_enter(group);
    _closingGroup = group;
    NSMutableSet<dispatch_group_t> *closing = TdLibClosingClients();
    @synchronized (closing) {
        [closing addObject:group];
    }
}

- (void)markClientClosing:(NSUInteger)generation {
    [_clientLock lock];
    if (_clientGeneration == generation) {
        [self markClientClosingLocked];
    }
    [_clientLock unlock];
}

- (NSUInteger)currentClientGeneration {
    [_clientLock lock];
    NSUInteger generation = _clientGeneration;
    [_clientLock unlock];
    return generation;
}

// Waits for closing clients (a reload, logOut or destroy) before a new client
// is made, and returns with _clientLock held and no closing client in this
// module. If this module's client is still closing after the wait, it is
// destroyed here; td_json_client_destroy returns once TDLib has closed it.
- (void)lockClientAfterClosing {
    while (YES) {
        TdLibAwaitClosingClients();
        [_clientLock lock];
        if (_client == NULL || _closingGroup == nil) return;
        dispatch_group_t group = _closingGroup;
        NSUInteger generation = _clientGeneration;
        [_clientLock unlock];
        // TdLibAwaitClosingClients forgets a group once its wait ends. A group
        // it still holds was registered after its snapshot (e.g. a remote
        // logout just now), so wait for it on the next pass.
        NSMutableSet<dispatch_group_t> *closing = TdLibClosingClients();
        BOOL notWaitedFor;
        @synchronized (closing) {
            notWaitedFor = [closing containsObject:group];
        }
        if (notWaitedFor) continue;
        // The wait for this client timed out: give up on it.
        [self destroyClientForGeneration:generation];
    }
}

- (void)invalidate {
    [_clientLock lock];
    _invalidated = YES;
    void *c = _client;
    if (c != NULL && _closingGroup == nil) {
        [self markClientClosingLocked];
        td_json_client_send(c, "{\"@type\":\"close\"}");
        // The loop calls -destroyClient on authorizationStateClosed. Start it
        // if only the low-level API was used; _receiveLock keeps it from
        // reading while a td_json_client_receive call is still in flight.
        [self ensureReceiveLoopLocked];
    }
    [_clientLock unlock];
    [super invalidate];
}

// ==================== Event Emitter ====================

- (NSArray<NSString *> *)supportedEvents {
    return @[@"tdlib-update"];
}

- (void)startObserving {
    _hasListeners = YES;
}

- (void)stopObserving {
    _hasListeners = NO;
}

// addListener / removeListeners are inherited from RCTEventEmitter — DO NOT
// override with no-ops here. Overriding breaks the internal listener counter,
// and sendEventWithName will silently drop every update.

// ==================== Receive Loop ====================

// Starts the receive loop unless it is already running. Call with _clientLock
// held, right after the client is set, so -invalidate always sees a client
// together with the loop state that belongs to it.
- (void)ensureReceiveLoopLocked {
    if (_receiveLoopRunning || _client == NULL) return;
    _receiveLoopRunning = YES;
    // The loop serves only this client. After -destroyClient a new client gets
    // its own loop, and this one must not keep reading from it.
    NSUInteger generation = _clientGeneration;

    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSDate *nextReap = [NSDate dateWithTimeIntervalSinceNow:5.0];
        while (YES) {
            // The returned buffer is only valid until the next receive call,
            // so copy it before releasing _receiveLock.
            [self->_receiveLock lock];
            [self->_clientLock lock];
            void *c = self->_client;
            BOOL current = c != NULL && self->_receiveLoopRunning && self->_clientGeneration == generation;
            [self->_clientLock unlock];
            if (!current) {
                [self->_receiveLock unlock];
                break;
            }
            const char *response = td_json_client_receive(c, 1.0);
            NSString *responseString = response ? [NSString stringWithUTF8String:response] : nil;
            [self->_receiveLock unlock];

            // Reap timed-out requests periodically.
            if ([[NSDate date] compare:nextReap] == NSOrderedDescending) {
                [self reapTimedOutRequests];
                nextReap = [NSDate dateWithTimeIntervalSinceNow:5.0];
            }

            if (responseString == nil) continue;

            NSDictionary *responseDict = TdLibParseJSON(responseString);
            if (!responseDict) continue;

            NSString *type = TdLibString(responseDict[@"@type"]) ?: @"unknown";

            // A reply to a request: settle its promise. A reply with an
            // @extra of the caller's own (td_json_client_send) is not emitted.
            [self settlePendingRequest:responseDict raw:responseString];
            if (responseDict[@"@extra"]) continue;

            // A logOut, destroy or close (ours, a raw request or a remote
            // session termination) ends this client. Mark it closing before
            // JS sees the update, so a startTdLib waits for Closed.
            NSString *authState = TdLibAuthorizationStateType(responseDict);
            if (TdLibIsClosingState(authState)) {
                [self markClientClosing:generation];
            }

            // Emit update events — always try; RCTEventEmitter drops if nobody
            // is subscribed yet, but checking _hasListeners from a bg thread
            // has a race window where we'd drop a legitimately-observed event.
            // After -invalidate the JS runtime this instance served is gone.
            if ([type hasPrefix:@"update"] && !self->_invalidated) {
                NSDictionary *event = @{
                    @"type": type,
                    @"raw": responseString
                };
                [self sendEventWithName:@"tdlib-update" body:event];
            }

            // If TDLib closed (after logOut/destroy), tear down the client so the
            // next startTdLib can create a fresh one. Only this loop's client:
            // a forced teardown may already have replaced it with a new one.
            if (TdLibIsClosedUpdate(responseDict)) {
                [self destroyClientForGeneration:generation];
                break;
            }
        }
    });
}

// Settles the promise of a request this module sent, if `response` is its
// reply. Returns NO for updates and for replies to td_json_client_send.
- (BOOL)settlePendingRequest:(NSDictionary *)response raw:(NSString *)responseString {
    NSString *extra = TdLibString(response[@"@extra"]);
    if (!extra) return NO;
    [_promiseLock lock];
    RCTPromiseResolveBlock resolve = _pendingResolvers[extra];
    RCTPromiseRejectBlock reject = _pendingRejectors[extra];
    [_pendingResolvers removeObjectForKey:extra];
    [_pendingRejectors removeObjectForKey:extra];
    [_pendingDeadlines removeObjectForKey:extra];
    [_promiseLock unlock];
    if (!resolve) return NO;
    if (!TdLibRejectIfError(response, reject)) {
        resolve(TdLibStripExtra(responseString, extra));
    }
    return YES;
}

- (void)reapTimedOutRequests {
    NSDate *now = [NSDate date];
    NSMutableArray<NSString *> *expired = nil;
    [_promiseLock lock];
    for (NSString *reqId in _pendingDeadlines) {
        if ([now compare:_pendingDeadlines[reqId]] == NSOrderedDescending) {
            if (!expired) expired = [NSMutableArray new];
            [expired addObject:reqId];
        }
    }
    NSMutableArray *toReject = nil;
    if (expired) {
        toReject = [NSMutableArray new];
        for (NSString *reqId in expired) {
            RCTPromiseRejectBlock reject = _pendingRejectors[reqId];
            if (reject) [toReject addObject:reject];
            [_pendingResolvers removeObjectForKey:reqId];
            [_pendingRejectors removeObjectForKey:reqId];
            [_pendingDeadlines removeObjectForKey:reqId];
        }
    }
    [_promiseLock unlock];
    for (RCTPromiseRejectBlock reject in toReject) {
        reject(@"TDLIB_TIMEOUT", @"TDLib request timed out", nil);
    }
}

// ==================== Request Helpers ====================

// Every method that needs a client checks for it before its arguments, as
// Android's requireClient does, so both platforms reject with the same code.
// sendTdLibRequest checks again for a client that goes away meanwhile.
- (BOOL)rejectIfNoClient:(RCTPromiseRejectBlock)reject {
    [_clientLock lock];
    BOOL hasClient = _client != NULL;
    [_clientLock unlock];
    if (!hasClient) {
        reject(@"CLIENT_NOT_INITIALIZED", @"TDLib client is not initialized", nil);
    }
    return !hasClient;
}

- (NSString *)nextRequestId {
    [_promiseLock lock];
    NSString *reqId = [NSString stringWithFormat:@"rn_tdlib_%d", _nextRequestId++];
    [_promiseLock unlock];
    return reqId;
}

/**
 * Send a TDLib request and resolve with the raw JSON response string.
 */
- (void)sendTdLibRequest:(NSDictionary *)request
                 resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject {
    [self sendTdLibRequest:request timeout:kTdLibRequestTimeoutSeconds resolve:resolve reject:reject];
}

/**
 * Same as above with an explicit timeout; kTdLibNoTimeout waits for TDLib
 * however long it takes.
 */
- (void)sendTdLibRequest:(NSDictionary *)request
                 timeout:(NSTimeInterval)timeout
                 resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject {
    [self sendTdLibRequest:request timeout:timeout generation:kTdLibAnyGeneration resolve:resolve reject:reject];
}

/**
 * Sends only to the client of `generation` (from -currentClientGeneration),
 * so a call made of several requests never reaches a client created after it
 * started. If that client is gone (destroyed, or replaced by a newer one),
 * rejects CLIENT_CLOSED. Call it only after checking a client exists
 * (-rejectIfNoClient), so a call that starts with no client still gets
 * CLIENT_NOT_INITIALIZED.
 */
- (void)sendTdLibRequest:(NSDictionary *)request
                 timeout:(NSTimeInterval)timeout
              generation:(NSUInteger)generation
                 resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject {
    NSString *reqId = [self nextRequestId];

    NSMutableDictionary *requestWithExtra = [request mutableCopy];
    requestWithExtra[@"@extra"] = reqId;

    // dataWithJSONObject throws instead of failing on objects JSON cannot hold.
    if (![NSJSONSerialization isValidJSONObject:requestWithExtra]) {
        reject(@"JSON_ERROR", @"Request cannot be serialized to JSON", nil);
        return;
    }
    NSError *error = nil;
    NSData *jsonData = [NSJSONSerialization dataWithJSONObject:requestWithExtra options:0 error:&error];
    if (!jsonData) {
        reject(@"JSON_ERROR", error.localizedDescription ?: @"Request cannot be serialized to JSON", nil);
        return;
    }
    NSString *jsonString = [[NSString alloc] initWithData:jsonData encoding:NSUTF8StringEncoding];

    // Send under _clientLock: -destroyClient detaches the client under the same
    // lock before destroying it, so the pointer stays valid for this send.
    [_clientLock lock];
    void *c = _client;
    // A pinned call had a client when it started, so a missing or replaced
    // client means it closed meanwhile. Check this before the NULL check:
    // -destroyClient clears _client without bumping _clientGeneration.
    if (generation != kTdLibAnyGeneration && (c == NULL || _clientGeneration != generation)) {
        [_clientLock unlock];
        reject(@"CLIENT_CLOSED", @"TDLib client was closed", nil);
        return;
    }
    if (c == NULL) {
        [_clientLock unlock];
        reject(@"CLIENT_NOT_INITIALIZED", @"TDLib client is not initialized", nil);
        return;
    }

    [_promiseLock lock];
    _pendingResolvers[reqId] = resolve;
    _pendingRejectors[reqId] = reject;
    if (timeout > 0) {
        _pendingDeadlines[reqId] = [NSDate dateWithTimeIntervalSinceNow:timeout];
    }
    [_promiseLock unlock];

    td_json_client_send(c, [jsonString UTF8String]);
    // A client made by td_json_client_create has no receive loop yet. Without
    // one this promise would never settle or time out.
    [self ensureReceiveLoopLocked];
    [_clientLock unlock];
}

/**
 * Send a TDLib request and resolve with NSDictionary { raw: jsonString }.
 * Matches Android's WritableMap { raw: ... } return pattern.
 */
- (void)sendTdLibRequestWithRawResult:(NSDictionary *)request
                              resolve:(RCTPromiseResolveBlock)resolve
                               reject:(RCTPromiseRejectBlock)reject {
    [self sendTdLibRequestWithRawResult:request timeout:kTdLibRequestTimeoutSeconds resolve:resolve reject:reject];
}

- (void)sendTdLibRequestWithRawResult:(NSDictionary *)request
                              timeout:(NSTimeInterval)timeout
                              resolve:(RCTPromiseResolveBlock)resolve
                               reject:(RCTPromiseRejectBlock)reject {
    [self sendTdLibRequest:request timeout:timeout resolve:^(id result) {
        resolve(@{@"raw": result ?: @""});
    } reject:reject];
}

// ==================== startTdLib State ====================

// Creates or takes over a client and sets its parameters, settling every
// promise in `resolvers`/`rejectors` with the result. Blocks while an earlier
// client is closing, so it must not run on the receive loop's thread.
- (void)beginStart:(NSDictionary *)params
         resolvers:(NSArray<RCTPromiseResolveBlock> *)resolvers
         rejectors:(NSArray<RCTPromiseRejectBlock> *)rejectors {
    NSUInteger generation = 0;
    @try {
        // TDLib logs only fatal errors, as on Android. The setting is global
        // and synchronous, so it also covers a client that is taken over.
        td_json_client_execute(NULL, "{\"@type\":\"setLogVerbosityLevel\",\"new_verbosity_level\":0}");

        // A client that is logging out or being destroyed cannot be reused:
        // wait until it has closed, then start a new one.
        [self lockClientAfterClosing];
        if (_invalidated) {
            [_clientLock unlock];
            for (RCTPromiseRejectBlock reject in rejectors) {
                reject(@"MODULE_INVALIDATED", @"The React Native runtime that owns this module was reloaded or destroyed", nil);
            }
            return;
        }
        if (_client != NULL && _clientStarted) {
            [_clientLock unlock];
            for (RCTPromiseResolveBlock resolve in resolvers) {
                resolve(@"TDLib already started");
            }
            return;
        }
        NSArray<RCTPromiseRejectBlock> *stale = nil;
        if (_startResolvers) {
            if (_client != NULL && _startGeneration == _clientGeneration) {
                // setTdlibParameters is already in flight; share its result.
                [_startResolvers addObjectsFromArray:resolvers];
                [_startRejectors addObjectsFromArray:rejectors];
                [_clientLock unlock];
                return;
            }
            // That start's client is already gone and its failure has not
            // been reported yet. Settle it here and start a new client.
            stale = _startRejectors;
            _startResolvers = nil;
            _startRejectors = nil;
        }
        // A client from td_json_client_create is taken over, not replaced.
        BOOL adopt = _client != NULL;
        if (!adopt) {
            _client = td_json_client_create();
            _clientGeneration++;
            _clientStarted = NO;
        }
        generation = _clientGeneration;
        _startGeneration = generation;
        _startResolvers = [resolvers mutableCopy];
        _startRejectors = [rejectors mutableCopy];
        [self ensureReceiveLoopLocked];
        [_clientLock unlock];

        for (RCTPromiseRejectBlock reject in stale) {
            reject(@"CLIENT_CLOSED", @"TDLib client was closed", nil);
        }
        if (adopt) {
            [self adoptClient:generation params:params];
        } else {
            [self sendTdlibParameters:params generation:generation];
        }
    } @catch (NSException *exception) {
        if (generation != 0) {
            [self failStart:generation code:@"TDLIB_START_ERROR" message:exception.reason destroy:YES];
        } else {
            for (RCTPromiseRejectBlock reject in rejectors) {
                reject(@"TDLIB_START_ERROR", exception.reason, nil);
            }
        }
    }
}

- (void)sendTdlibParameters:(NSDictionary *)params generation:(NSUInteger)generation {
    [self sendTdLibRequest:params resolve:^(id result) {
        [self finishStart:generation message:@"TDLib service started successfully"];
    } reject:^(NSString *code, NSString *message, NSError *error) {
        [self failStart:generation code:code message:message destroy:YES];
    }];
}

// A client from td_json_client_create may already have parameters (sent with
// td_json_client_send). Send them only while TDLib still waits for them.
- (void)adoptClient:(NSUInteger)generation params:(NSDictionary *)params {
    [self sendTdLibRequest:@{@"@type": @"getAuthorizationState"} resolve:^(id result) {
        NSString *state = TdLibString(TdLibParseJSON(result)[@"@type"]);
        if ([state isEqualToString:@"authorizationStateWaitTdlibParameters"]) {
            [self sendTdlibParameters:params generation:generation];
        } else if (TdLibIsClosingState(state)) {
            // The caller's client is logging out or closing. Wait for it to
            // close, then start a new client for the same promises. This runs
            // on the receive loop, which has to stay free to see Closed.
            [self markClientClosing:generation];
            NSArray<RCTPromiseResolveBlock> *resolvers = nil;
            NSArray<RCTPromiseRejectBlock> *rejectors = nil;
            [self->_clientLock lock];
            if (self->_startResolvers && self->_startGeneration == generation) {
                resolvers = self->_startResolvers;
                rejectors = self->_startRejectors;
                self->_startResolvers = nil;
                self->_startRejectors = nil;
            }
            [self->_clientLock unlock];
            if (resolvers) {
                dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                    [self beginStart:params resolvers:resolvers rejectors:rejectors];
                });
            }
        } else {
            [self finishStart:generation message:@"TDLib already started"];
        }
    } reject:^(NSString *code, NSString *message, NSError *error) {
        // No answer (a timeout, or the client went away). The client belongs
        // to the caller, who may already be using it: keep it.
        [self failStart:generation code:code message:message destroy:NO];
    }];
}

- (void)finishStart:(NSUInteger)generation message:(NSString *)message {
    [_clientLock lock];
    if (_client != NULL && _clientGeneration == generation) {
        _clientStarted = YES;
    }
    NSArray<RCTPromiseResolveBlock> *resolvers = nil;
    if (_startResolvers && _startGeneration == generation) {
        resolvers = _startResolvers;
        _startResolvers = nil;
        _startRejectors = nil;
    }
    [_clientLock unlock];
    for (RCTPromiseResolveBlock resolve in resolvers) {
        resolve(message);
    }
}

// The start failed (bad parameters, a TDLib error, a timeout). With `destroy`,
// close the half-initialized client so the next startTdLib creates a fresh one
// and sends setTdlibParameters again.
- (void)failStart:(NSUInteger)generation
             code:(NSString *)code
          message:(NSString *)message
          destroy:(BOOL)destroy {
    [_clientLock lock];
    NSArray<RCTPromiseRejectBlock> *rejectors = nil;
    if (_startRejectors && _startGeneration == generation) {
        rejectors = _startRejectors;
        _startResolvers = nil;
        _startRejectors = nil;
    }
    BOOL current = destroy && _client != NULL && _clientGeneration == generation && !_clientStarted;
    if (current) {
        // A startTdLib that runs before the teardown below sees a closing
        // client and waits for it.
        [self markClientClosingLocked];
    }
    [_clientLock unlock];
    if (current) {
        [self destroyClientForGeneration:generation];
    }
    // Reject only after the teardown, so a retry from JS cannot see the old client.
    for (RCTPromiseRejectBlock reject in rejectors) {
        reject(code ?: @"TDLIB_START_ERROR", message ?: @"TDLib failed to start", nil);
    }
}

// ==================== Base API Methods ====================

RCT_EXPORT_METHOD(td_json_client_create:(RCTPromiseResolveBlock)resolve reject:(RCTPromiseRejectBlock)reject) {
    @try {
        [self lockClientAfterClosing];
        if (_invalidated) {
            [_clientLock unlock];
            reject(@"MODULE_INVALIDATED", @"The React Native runtime that owns this module was reloaded or destroyed", nil);
            return;
        }
        if (_client == NULL) {
            _client = td_json_client_create();
            _clientGeneration++;
            _clientStarted = NO;
        }
        [_clientLock unlock];
        resolve(@"TDLib client created");
    } @catch (NSException *exception) {
        reject(@"CREATE_CLIENT_ERROR", exception.reason, nil);
    }
}

// Runs a synchronous TDLib request and settles the promise with its result.
// TDLib's execute is static, so it gets NULL rather than a client pointer
// that another thread may be destroying.
- (void)executeTdLibRequest:(NSDictionary *)request
                  errorCode:(NSString *)errorCode
                    resolve:(RCTPromiseResolveBlock)resolve
                     reject:(RCTPromiseRejectBlock)reject {
    if (![NSJSONSerialization isValidJSONObject:request]) {
        reject(@"JSON_SERIALIZATION_ERROR", @"Request cannot be serialized to JSON", nil);
        return;
    }
    NSError *error = nil;
    NSData *requestData = [NSJSONSerialization dataWithJSONObject:request options:0 error:&error];
    if (!requestData) {
        reject(@"JSON_SERIALIZATION_ERROR", error.localizedDescription ?: @"Request cannot be serialized to JSON", nil);
        return;
    }

    NSString *requestString = [[NSString alloc] initWithData:requestData encoding:NSUTF8StringEncoding];
    const char *response = td_json_client_execute(NULL, [requestString UTF8String]);
    NSString *responseString = response ? [NSString stringWithUTF8String:response] : nil;

    if (responseString == nil) {
        reject(errorCode, @"No response from TDLib", nil);
        return;
    }
    // TDLib answers an unsupported or invalid request with an error object;
    // reject it like every asynchronous request does.
    if (!TdLibRejectIfError(TdLibParseJSON(responseString), reject)) {
        resolve(responseString);
    }
}

RCT_EXPORT_METHOD(td_json_client_execute:(NSDictionary *)request
                  resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject) {
    @try {
        if ([self rejectIfNoClient:reject]) return;
        if (![request isKindOfClass:[NSDictionary class]]) {
            TdLibRejectInvalidInput(reject, @"request must be an object");
            return;
        }

        [self executeTdLibRequest:request errorCode:@"EXECUTE_ERROR" resolve:resolve reject:reject];
    } @catch (NSException *exception) {
        reject(@"EXECUTE_EXCEPTION", exception.reason, nil);
    }
}

RCT_EXPORT_METHOD(getTextEntities:(NSString *)text
                  resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject) {
    @try {
        // Missing text is treated as empty text (no entities), as on Android.
        NSDictionary *request = @{
            @"@type": @"getTextEntities",
            @"text": TdLibString(text) ?: @""
        };
        [self executeTdLibRequest:request errorCode:@"GET_TEXT_ENTITIES_ERROR" resolve:resolve reject:reject];
    } @catch (NSException *exception) {
        reject(@"GET_TEXT_ENTITIES_EXCEPTION", exception.reason, nil);
    }
}

RCT_EXPORT_METHOD(td_json_client_send:(NSDictionary *)request
                  resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject) {
    @try {
        if ([self rejectIfNoClient:reject]) return;
        if (![request isKindOfClass:[NSDictionary class]]) {
            TdLibRejectInvalidInput(reject, @"request must be an object");
            return;
        }

        NSDictionary *actualRequest = request;

        // Handle legacy setTdlibParameters format with nested "parameters" key
        if ([request[@"@type"] isEqual:@"setTdlibParameters"] && request[@"parameters"]) {
            NSDictionary *params = request[@"parameters"];
            if (![params isKindOfClass:[NSDictionary class]]) {
                TdLibRejectInvalidInput(reject, @"parameters must be an object");
                return;
            }
            id apiId = params[@"api_id"];
            NSString *apiHash = TdLibNonBlankString(params[@"api_hash"]);
            if (!([apiId isKindOfClass:[NSNumber class]] || TdLibNonBlankString(apiId)) || !apiHash) {
                TdLibRejectInvalidInput(reject, @"parameters.api_id and parameters.api_hash must be provided");
                return;
            }
            NSString *dbPath = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES)[0]
                                stringByAppendingPathComponent:@"tdlib"];

            actualRequest = @{
                @"@type": @"setTdlibParameters",
                @"database_directory": dbPath,
                @"use_message_database": @YES,
                @"use_secret_chats": @YES,
                @"api_id": apiId,
                @"api_hash": apiHash,
                @"system_language_code": TdLibNonEmptyString(params[@"system_language_code"]) ?: @"en",
                @"device_model": TdLibNonEmptyString(params[@"device_model"]) ?: @"React Native",
                @"system_version": TdLibNonEmptyString(params[@"system_version"]) ?: @"1.0",
                @"application_version": TdLibNonEmptyString(params[@"application_version"]) ?: @"1.0",
                @"use_file_database": @YES
            };
        }

        // Fire-and-forget: matches TDLib C API semantics.
        // Caller retrieves response via td_json_client_receive.
        if (![NSJSONSerialization isValidJSONObject:actualRequest]) {
            reject(@"JSON_SERIALIZATION_ERROR", @"Request cannot be serialized to JSON", nil);
            return;
        }
        NSError *error = nil;
        NSData *jsonData = [NSJSONSerialization dataWithJSONObject:actualRequest options:0 error:&error];
        if (!jsonData) {
            reject(@"JSON_SERIALIZATION_ERROR", error.localizedDescription ?: @"Request cannot be serialized to JSON", nil);
            return;
        }

        NSString *jsonString = [[NSString alloc] initWithData:jsonData encoding:NSUTF8StringEncoding];
        // Send under _clientLock so -destroyClient cannot free the client mid-send.
        [_clientLock lock];
        void *c = _client;
        if (c != NULL) {
            td_json_client_send(c, [jsonString UTF8String]);
        }
        [_clientLock unlock];
        if (c == NULL) {
            reject(@"CLIENT_NOT_INITIALIZED", @"TDLib client is not initialized", nil);
            return;
        }
        resolve(@"Request sent successfully");
    } @catch (NSException *exception) {
        reject(@"SEND_EXCEPTION", exception.reason, nil);
    }
}

// Sends any TDLib function and resolves with TDLib's JSON result. The module
// owns @extra: sendTdLibRequest replaces the caller's one with its request id.
RCT_EXPORT_METHOD(invoke:(NSDictionary *)request
                  resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject) {
    @try {
        if ([self rejectIfNoClient:reject]) return;
        if (![request isKindOfClass:[NSDictionary class]]) {
            TdLibRejectInvalidInput(reject, @"request must be an object");
            return;
        }
        NSString *type = TdLibNonBlankString(request[@"@type"]);
        if (!type) {
            TdLibRejectInvalidInput(reject, @"request[\"@type\"] must be a non-empty string");
            return;
        }
        // Same rule as downloadFile: a synchronous download answers only when
        // the file is done, so it gets no timeout.
        id synchronous = request[@"synchronous"];
        BOOL waitsForFile = [type isEqualToString:@"downloadFile"] &&
            [synchronous isKindOfClass:[NSNumber class]] && [synchronous boolValue];
        [self sendTdLibRequest:request
                       timeout:waitsForFile ? kTdLibNoTimeout : kTdLibRequestTimeoutSeconds
                       resolve:resolve
                        reject:reject];
    } @catch (NSException *exception) {
        reject(@"INVOKE_EXCEPTION", exception.reason, nil);
    }
}

RCT_EXPORT_METHOD(td_json_client_receive:(RCTPromiseResolveBlock)resolve reject:(RCTPromiseRejectBlock)reject) {
    [_clientLock lock];
    void *c = _client;
    [_clientLock unlock];
    if (c == NULL) {
        reject(@"CLIENT_NOT_INITIALIZED", @"TDLib client not initialized", nil);
        return;
    }

    if (_receiveLoopRunning) {
        reject(@"RECEIVE_LOOP_ACTIVE",
               @"Cannot use td_json_client_receive while the high-level API (startTdLib) is active. "
               @"Use NativeEventEmitter to listen for 'tdlib-update' events instead.", nil);
        return;
    }

    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:10.0];
        while (YES) {
            [self->_receiveLock lock];
            [self->_clientLock lock];
            void *inner = self->_client;
            NSUInteger generation = self->_clientGeneration;
            // A startTdLib or a high-level request while this call waited
            // started the receive loop; from now on it reads the client.
            BOOL loopRunning = self->_receiveLoopRunning;
            [self->_clientLock unlock];
            if (inner == NULL || loopRunning) {
                [self->_receiveLock unlock];
                if (inner == NULL) {
                    reject(@"CLIENT_NOT_INITIALIZED", @"TDLib client not initialized", nil);
                } else {
                    reject(@"RECEIVE_LOOP_ACTIVE",
                           @"The high-level API (startTdLib) became active during td_json_client_receive. "
                           @"Use NativeEventEmitter to listen for 'tdlib-update' events instead.", nil);
                }
                return;
            }
            NSTimeInterval remaining = [deadline timeIntervalSinceNow];
            if (remaining <= 0) {
                [self->_receiveLock unlock];
                reject(@"RECEIVE_ERROR", @"No response from TDLib", nil);
                return;
            }
            const char *response = td_json_client_receive(inner, remaining);
            NSString *responseString = response ? [NSString stringWithUTF8String:response] : nil;
            [self->_receiveLock unlock];
            if (responseString == nil) continue;

            NSDictionary *dict = TdLibParseJSON(responseString);
            // TDLib hands each reply to whichever receive call is waiting. A
            // reply to a request this module sent (e.g. startTdLib taking over
            // this client) belongs to that promise; keep waiting for JS.
            if (dict && [self settlePendingRequest:dict raw:responseString]) continue;

            // This call may take the closing updates instead of the receive
            // loop (e.g. one still in flight when the runtime reloads), so it
            // handles them the same way the loop does.
            if (TdLibIsClosingState(TdLibAuthorizationStateType(dict))) {
                [self markClientClosing:generation];
            }
            if (TdLibIsClosedUpdate(dict)) {
                [self destroyClientForGeneration:generation];
            }
            resolve(responseString);
            return;
        }
    });
}

// ==================== High-Level API ====================

RCT_EXPORT_METHOD(startTdLib:(NSDictionary *)parameters
                  resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject) {
    @try {
        // Validate and build the parameters before any client exists, so a
        // bad value cannot leave a half-initialized client behind.
        if (![parameters isKindOfClass:[NSDictionary class]]) {
            TdLibRejectInvalidInput(reject, @"parameters must be an object");
            return;
        }
        id apiId = parameters[@"api_id"];
        NSString *apiHash = TdLibNonBlankString(parameters[@"api_hash"]);
        if (!([apiId isKindOfClass:[NSNumber class]] || TdLibNonBlankString(apiId)) || !apiHash) {
            TdLibRejectInvalidInput(reject, @"api_id and api_hash must be provided");
            return;
        }
        id useTestDc = parameters[@"use_test_dc"];

        // Optional storage parameters. Absent ones keep the defaults this
        // module always used; an empty directory also means the default.
        NSString *databaseDirectory, *filesDirectory, *encryptionKey;
        BOOL useFileDatabase, useChatInfoDatabase, useMessageDatabase, useSecretChats;
        if (!TdLibFieldString(parameters, @"", @"database_directory", &databaseDirectory, reject) ||
            !TdLibFieldString(parameters, @"", @"files_directory", &filesDirectory, reject) ||
            !TdLibFieldString(parameters, @"", @"database_encryption_key", &encryptionKey, reject) ||
            !TdLibFieldBool(parameters, @"", @"use_file_database", YES, &useFileDatabase, reject) ||
            !TdLibFieldBool(parameters, @"", @"use_chat_info_database", NO, &useChatInfoDatabase, reject) ||
            !TdLibFieldBool(parameters, @"", @"use_message_database", YES, &useMessageDatabase, reject) ||
            !TdLibFieldBool(parameters, @"", @"use_secret_chats", YES, &useSecretChats, reject)) {
            return;
        }
        // TDLib JSON reads bytes as base64; send it in the standard form.
        NSString *encryptionKeyBase64 = encryptionKey ? TdLibNormalizedBase64(encryptionKey) : @"";
        if (!encryptionKeyBase64) {
            TdLibRejectInvalidInput(reject, @"database_encryption_key must be a base64 string");
            return;
        }

        NSString *dbPath = databaseDirectory.length > 0 ? databaseDirectory :
            [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES)[0]
             stringByAppendingPathComponent:@"tdlib"];

        NSMutableDictionary *params = [@{
            @"@type": @"setTdlibParameters",
            @"database_directory": dbPath,
            @"files_directory": filesDirectory ?: @"",
            @"use_message_database": @(useMessageDatabase),
            @"use_secret_chats": @(useSecretChats),
            @"api_id": apiId,
            @"api_hash": apiHash,
            @"system_language_code": TdLibNonEmptyString(parameters[@"system_language_code"]) ?: @"en",
            @"device_model": TdLibNonEmptyString(parameters[@"device_model"]) ?: @"React Native",
            @"system_version": TdLibNonEmptyString(parameters[@"system_version"]) ?: @"1.0",
            @"application_version": TdLibNonEmptyString(parameters[@"application_version"]) ?: @"1.0",
            @"use_file_database": @(useFileDatabase),
            @"use_chat_info_database": @(useChatInfoDatabase),
            @"use_test_dc": @([useTestDc isKindOfClass:[NSNumber class]] && [useTestDc boolValue])
        } mutableCopy];
        // An empty key is TDLib's default, so it is left out as before.
        if (encryptionKeyBase64.length > 0) {
            params[@"database_encryption_key"] = encryptionKeyBase64;
        }

        [self beginStart:params resolvers:@[resolve] rejectors:@[reject]];
    } @catch (NSException *exception) {
        reject(@"TDLIB_START_ERROR", exception.reason, nil);
    }
}

RCT_EXPORT_METHOD(login:(NSDictionary *)userDetails
                  resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject) {
    @try {
        if ([self rejectIfNoClient:reject]) return;
        id countryCodeValue = [userDetails isKindOfClass:[NSDictionary class]] ? userDetails[@"countrycode"] : nil;
        id phoneNumberValue = [userDetails isKindOfClass:[NSDictionary class]] ? userDetails[@"phoneNumber"] : nil;
        // Numbers are accepted too, as before; NSNull is not.
        NSString *countryCode = [countryCodeValue isKindOfClass:[NSNumber class]] ? [countryCodeValue stringValue] : TdLibString(countryCodeValue);
        NSString *phoneNumber = [phoneNumberValue isKindOfClass:[NSNumber class]] ? [phoneNumberValue stringValue] : TdLibString(phoneNumberValue);
        if (countryCode.length == 0 || phoneNumber.length == 0) {
            reject(@"INVALID_INPUT", @"Both countrycode and phoneNumber must be provided", nil);
            return;
        }

        NSString *fullPhoneNumber = [NSString stringWithFormat:@"%@%@", countryCode, phoneNumber];

        NSDictionary *request = @{
            @"@type": @"setAuthenticationPhoneNumber",
            @"phone_number": fullPhoneNumber,
            @"settings": @{
                @"@type": @"phoneNumberAuthenticationSettings",
                @"allow_flash_call": @NO,
                @"allow_missed_call": @NO,
                @"is_current_phone_number": @YES,
                @"allow_sms_retriever_api": @YES
            }
        };

        [self sendTdLibRequest:request resolve:^(id result) {
            resolve(@"Phone number set successfully");
        } reject:reject];
    } @catch (NSException *exception) {
        reject(@"LOGIN_EXCEPTION", exception.reason, nil);
    }
}

RCT_EXPORT_METHOD(verifyPhoneNumber:(NSString *)otp
                  resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject) {
    if ([self rejectIfNoClient:reject]) return;
    if (!TdLibNonBlankString(otp)) {
        reject(@"INVALID_INPUT", @"otp must be provided", nil);
        return;
    }
    NSDictionary *request = @{
        @"@type": @"checkAuthenticationCode",
        @"code": otp
    };
    [self sendTdLibRequest:request resolve:^(id result) {
        resolve(@"Verification successful");
    } reject:reject];
}

RCT_EXPORT_METHOD(verifyPassword:(NSString *)password
                  resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject) {
    if ([self rejectIfNoClient:reject]) return;
    if (!TdLibNonEmptyString(password)) {
        reject(@"INVALID_INPUT", @"password must be provided", nil);
        return;
    }
    NSDictionary *request = @{
        @"@type": @"checkAuthenticationPassword",
        @"password": password
    };
    [self sendTdLibRequest:request resolve:^(id result) {
        resolve(@"Password verification successful");
    } reject:reject];
}

RCT_EXPORT_METHOD(getAuthorizationState:(RCTPromiseResolveBlock)resolve
                              reject:(RCTPromiseRejectBlock)reject) {
    // Match Android: return only {"@type": "..."} for shape parity.
    [self sendTdLibRequest:@{@"@type": @"getAuthorizationState"} resolve:^(id result) {
        NSData *data = [result dataUsingEncoding:NSUTF8StringEncoding];
        NSDictionary *dict = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        NSString *type = dict[@"@type"];
        if (type) {
            NSData *out = [NSJSONSerialization dataWithJSONObject:@{@"@type": type} options:0 error:nil];
            resolve([[NSString alloc] initWithData:out encoding:NSUTF8StringEncoding]);
        } else {
            resolve(result);
        }
    } reject:reject];
}

RCT_EXPORT_METHOD(getProfile:(RCTPromiseResolveBlock)resolve
                          reject:(RCTPromiseRejectBlock)reject) {
    [self sendTdLibRequest:@{@"@type": @"getMe"} resolve:resolve reject:reject];
}

RCT_EXPORT_METHOD(logout:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject) {
    NSUInteger generation = [self currentClientGeneration];
    [self sendTdLibRequest:@{@"@type": @"logOut"} resolve:^(id result) {
        // TDLib closes the client after logOut. Mark it closing now, so a
        // startTdLib right after this waits for authorizationStateClosed and
        // then starts a fresh client.
        [self markClientClosing:generation];
        resolve(@"Logout successful");
    } reject:reject];
}

RCT_EXPORT_METHOD(destroy:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject) {
    NSUInteger generation = [self currentClientGeneration];
    [self sendTdLibRequest:@{@"@type": @"destroy"} resolve:^(id result) {
        // Keep the receive loop running, as Android does: it emits
        // authorizationStateClosing/Closed on tdlib-update and tears the
        // client down on Closed. Tearing it down here dropped those updates.
        [self markClientClosing:generation];
        resolve(@"TDLib destroyed");
    } reject:reject];
}

// ==================== Chat Operations ====================

RCT_EXPORT_METHOD(getChat:(double)chatId
                  resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject) {
    [self sendTdLibRequestWithRawResult:@{@"@type": @"getChat", @"chat_id": @((long long)chatId)}
                                resolve:resolve reject:reject];
}

RCT_EXPORT_METHOD(openChat:(double)chatId
                  resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject) {
    [self sendTdLibRequest:@{@"@type": @"openChat", @"chat_id": @((long long)chatId)} resolve:^(id result) {
        // After opening, fetch the chat to return updated data wrapped in {raw}
        [self sendTdLibRequestWithRawResult:@{@"@type": @"getChat", @"chat_id": @((long long)chatId)}
                                    resolve:resolve reject:reject];
    } reject:reject];
}

RCT_EXPORT_METHOD(closeChat:(double)chatId
                  resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject) {
    [self sendTdLibRequest:@{@"@type": @"closeChat", @"chat_id": @((long long)chatId)} resolve:^(id result) {
        resolve(@{@"success": @YES});
    } reject:reject];
}

RCT_EXPORT_METHOD(searchPublicChat:(NSString *)username
                  resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject) {
    if ([self rejectIfNoClient:reject]) return;
    NSString *trimmed = [TdLibString(username) stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    NSString *clean = [trimmed hasPrefix:@"@"] ? [trimmed substringFromIndex:1] : trimmed;
    if (clean.length == 0) {
        TdLibRejectInvalidInput(reject, @"username must be a non-empty string");
        return;
    }
    [self sendTdLibRequest:@{@"@type": @"searchPublicChat", @"username": clean} resolve:resolve reject:reject];
}

RCT_EXPORT_METHOD(searchChats:(NSString *)query
                  limit:(NSInteger)limit
                  resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject) {
    if ([self rejectIfNoClient:reject]) return;
    // An empty or missing query is valid (TDLib returns recently found
    // chats). Trimmed, as on Android.
    NSString *safeQuery = [TdLibString(query) ?: @"" stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    int safeLimit = (int)MAX(1, MIN(limit, 50));
    // Match Android: return JSON array of full chat objects, preserving order.
    [self sendTdLibRequest:@{@"@type": @"searchChats", @"query": safeQuery, @"limit": @(safeLimit)} resolve:^(id result) {
        NSDictionary *dict = TdLibParseJSON(result);
        NSArray *chatIds = [dict[@"chat_ids"] isKindOfClass:[NSArray class]] ? dict[@"chat_ids"] : nil;
        if (!chatIds || chatIds.count == 0) {
            resolve(@"[]");
            return;
        }
        NSUInteger count = chatIds.count;
        NSMutableArray *results = [[NSMutableArray alloc] initWithCapacity:count];
        for (NSUInteger i = 0; i < count; i++) [results addObject:[NSNull null]];
        dispatch_group_t group = dispatch_group_create();
        for (NSUInteger i = 0; i < count; i++) {
            dispatch_group_enter(group);
            NSUInteger index = i;
            [self sendTdLibRequest:@{@"@type": @"getChat", @"chat_id": chatIds[i]}
                           resolve:^(id chatResult) {
                @synchronized (results) {
                    if (chatResult) results[index] = chatResult;
                }
                dispatch_group_leave(group);
            } reject:^(NSString *code, NSString *message, NSError *error) {
                dispatch_group_leave(group);
            }];
        }
        dispatch_group_notify(group, dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
            NSMutableArray *ordered = [NSMutableArray new];
            for (id item in results) {
                if (item != [NSNull null]) [ordered addObject:item];
            }
            NSString *json = [NSString stringWithFormat:@"[%@]", [ordered componentsJoinedByString:@","]];
            resolve(json);
        });
    } reject:reject];
}

RCT_EXPORT_METHOD(joinChat:(double)chatId
                  resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject) {
    [self sendTdLibRequestWithRawResult:@{@"@type": @"joinChat", @"chat_id": @((long long)chatId)}
                                resolve:resolve reject:reject];
}

RCT_EXPORT_METHOD(leaveChat:(double)chatId
                  resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject) {
    [self sendTdLibRequestWithRawResult:@{@"@type": @"leaveChat", @"chat_id": @((long long)chatId)}
                                resolve:resolve reject:reject];
}

RCT_EXPORT_METHOD(createPrivateChat:(double)userId
                  resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject) {
    [self sendTdLibRequest:@{@"@type": @"createPrivateChat", @"user_id": @((long long)userId), @"force": @NO}
                   resolve:resolve reject:reject];
}

RCT_EXPORT_METHOD(getChatMember:(double)chatId
                  userId:(double)userId
                  resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject) {
    NSDictionary *request = @{
        @"@type": @"getChatMember",
        @"chat_id": @((long long)chatId),
        @"member_id": @{
            @"@type": @"messageSenderUser",
            @"user_id": @((long long)userId)
        }
    };
    [self sendTdLibRequestWithRawResult:request resolve:resolve reject:reject];
}

RCT_EXPORT_METHOD(getSupergroup:(double)supergroupId
                  resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject) {
    [self sendTdLibRequestWithRawResult:@{@"@type": @"getSupergroup", @"supergroup_id": @((long long)supergroupId)}
                                resolve:resolve reject:reject];
}

// ==================== Chat List ====================

RCT_EXPORT_METHOD(loadChats:(NSInteger)limit
                  resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject) {
    NSDictionary *request = @{
        @"@type": @"loadChats",
        @"limit": @(limit)
    };
    [self sendTdLibRequest:request resolve:^(id result) {
        resolve(@"Chats loaded successfully");
    } reject:^(NSString *code, NSString *message, NSError *error) {
        // Error 404 means end of chat list
        if ([code isEqualToString:@"404"]) {
            resolve(@"No more chats to load");
        } else {
            reject(code, message, error);
        }
    }];
}

RCT_EXPORT_METHOD(getChats:(NSInteger)limit
                  resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject) {
    NSDictionary *request = @{
        @"@type": @"getChats",
        @"limit": @(limit)
    };
    [self sendTdLibRequest:request resolve:^(id result) {
        NSDictionary *dict = TdLibParseJSON(result);
        NSArray *chatIds = [dict[@"chat_ids"] isKindOfClass:[NSArray class]] ? dict[@"chat_ids"] : nil;

        if (!chatIds || chatIds.count == 0) {
            resolve(@"[]");
            return;
        }

        NSUInteger count = chatIds.count;
        NSMutableArray *results = [[NSMutableArray alloc] initWithCapacity:count];
        for (NSUInteger i = 0; i < count; i++) {
            [results addObject:[NSNull null]];
        }
        dispatch_group_t group = dispatch_group_create();

        for (NSUInteger i = 0; i < count; i++) {
            dispatch_group_enter(group);
            NSUInteger index = i;
            [self sendTdLibRequest:@{@"@type": @"getChat", @"chat_id": chatIds[i]}
                           resolve:^(id chatResult) {
                @synchronized (results) {
                    results[index] = chatResult ?: [NSNull null];
                }
                dispatch_group_leave(group);
            } reject:^(NSString *code, NSString *message, NSError *error) {
                dispatch_group_leave(group);
            }];
        }

        dispatch_group_notify(group, dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
            NSMutableArray *ordered = [NSMutableArray new];
            for (id item in results) {
                if (item != [NSNull null]) {
                    [ordered addObject:item];
                }
            }
            NSString *json = [NSString stringWithFormat:@"[%@]", [ordered componentsJoinedByString:@","]];
            resolve(json);
        });
    } reject:reject];
}

// ==================== Message Operations ====================

RCT_EXPORT_METHOD(getMessage:(double)chatId
                  messageId:(double)messageId
                  resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject) {
    NSDictionary *request = @{
        @"@type": @"getMessage",
        @"chat_id": @((long long)chatId),
        @"message_id": @((long long)messageId)
    };
    [self sendTdLibRequestWithRawResult:request resolve:resolve reject:reject];
}

RCT_EXPORT_METHOD(getChatHistory:(double)chatId
                  fromMessageId:(double)fromMessageId
                  limit:(NSInteger)limit
                  offset:(NSInteger)offset
                  resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject) {
    NSDictionary *request = @{
        @"@type": @"getChatHistory",
        @"chat_id": @((long long)chatId),
        @"from_message_id": @((long long)fromMessageId),
        @"offset": @(offset),
        @"limit": @(limit),
        @"only_local": @NO
    };
    [self sendTdLibRequest:request resolve:^(id result) {
        NSData *data = [result dataUsingEncoding:NSUTF8StringEncoding];
        NSDictionary *dict = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        NSArray *messages = dict[@"messages"];

        NSMutableArray *resultArray = [NSMutableArray new];
        if (messages) {
            for (NSDictionary *message in messages) {
                NSData *msgData = [NSJSONSerialization dataWithJSONObject:message options:0 error:nil];
                NSString *msgJson = [[NSString alloc] initWithData:msgData encoding:NSUTF8StringEncoding];
                [resultArray addObject:@{@"raw_json": msgJson}];
            }
        }
        resolve(resultArray);
    } reject:reject];
}

RCT_EXPORT_METHOD(sendMessage:(double)chatId
                  text:(NSString *)text
                  replyToMessageId:(double)replyToMessageId
                  resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject) {
    if ([self rejectIfNoClient:reject]) return;
    if (!TdLibNonEmptyString(text)) {
        TdLibRejectInvalidInput(reject, @"text must be a non-empty string");
        return;
    }
    NSMutableDictionary *request = [@{
        @"@type": @"sendMessage",
        @"chat_id": @((long long)chatId),
        @"input_message_content": @{
            @"@type": @"inputMessageText",
            @"text": @{
                @"@type": @"formattedText",
                @"text": text
            }
        }
    } mutableCopy];

    if (replyToMessageId > 0) {
        request[@"reply_to"] = @{
            @"@type": @"inputMessageReplyToMessage",
            @"message_id": @((long long)replyToMessageId)
        };
    }

    [self sendTdLibRequestWithRawResult:request resolve:resolve reject:reject];
}

RCT_EXPORT_METHOD(viewMessages:(double)chatId
                  messageIds:(NSArray *)messageIds
                  forceRead:(BOOL)forceRead
                  resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject) {
    if ([self rejectIfNoClient:reject]) return;
    if (![messageIds isKindOfClass:[NSArray class]]) {
        TdLibRejectInvalidInput(reject, @"messageIds must be an array");
        return;
    }
    NSDictionary *request = @{
        @"@type": @"viewMessages",
        @"chat_id": @((long long)chatId),
        @"message_ids": messageIds,
        @"source": @{@"@type": @"messageSourceChatHistory"},
        @"force_read": @(forceRead)
    };
    [self sendTdLibRequest:request resolve:resolve reject:reject];
}

RCT_EXPORT_METHOD(getMessageThread:(double)chatId
                  messageId:(double)messageId
                  resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject) {
    NSDictionary *request = @{
        @"@type": @"getMessageThread",
        @"chat_id": @((long long)chatId),
        @"message_id": @((long long)messageId)
    };
    [self sendTdLibRequestWithRawResult:request resolve:resolve reject:reject];
}

RCT_EXPORT_METHOD(getMessageThreadHistory:(double)chatId
                  messageThreadId:(double)messageThreadId
                  fromMessageId:(double)fromMessageId
                  offset:(NSInteger)offset
                  limit:(NSInteger)limit
                  resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject) {
    NSDictionary *request = @{
        @"@type": @"getMessageThreadHistory",
        @"chat_id": @((long long)chatId),
        @"message_id": @((long long)messageThreadId),
        @"from_message_id": @((long long)fromMessageId),
        @"offset": @(offset),
        @"limit": @(MAX(1, limit))
    };
    [self sendTdLibRequestWithRawResult:request resolve:resolve reject:reject];
}

RCT_EXPORT_METHOD(getChatMessagePosition:(double)chatId
                  messageId:(double)messageId
                  threadId:(double)threadId
                  filter:(NSString *)filter
                  resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject) {
    if ([self rejectIfNoClient:reject]) return;
    // TDLib rejects these filters in getChatMessagePosition (TdApi javadoc).
    static NSSet<NSString *> *unsupported;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        unsupported = [NSSet setWithArray:@[
            @"searchMessagesFilterEmpty",
            @"searchMessagesFilterUnreadMention",
            @"searchMessagesFilterUnreadReaction",
            @"searchMessagesFilterUnreadPollVote",
            @"searchMessagesFilterFailedToSend"
        ]];
    });
    NSString *filterType = TdLibNonBlankString(filter);
    if (!filterType || [unsupported containsObject:filterType]) {
        TdLibRejectInvalidInput(reject, @"filter must be a SearchMessagesFilter supported by getChatMessagePosition, such as searchMessagesFilterPhotoAndVideo");
        return;
    }

    NSMutableDictionary *request = [@{
        @"@type": @"getChatMessagePosition",
        @"chat_id": @((long long)chatId),
        @"message_id": @((long long)messageId),
        @"filter": @{@"@type": filterType}
    } mutableCopy];

    if (threadId != 0) {
        request[@"topic_id"] = @{@"@type": @"messageTopicForum", @"forum_topic_id": @((int)threadId)};
    }

    [self sendTdLibRequest:request resolve:^(id result) {
        NSDictionary *dict = TdLibParseJSON(result);

        NSMutableDictionary *response = [@{@"raw": result ?: @""} mutableCopy];
        if (dict[@"count"]) {
            response[@"count"] = dict[@"count"];
        }
        resolve(response);
    } reject:reject];
}

RCT_EXPORT_METHOD(getMessagesCompat:(double)chatId
                  messageIds:(NSArray *)messageIds
                  resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject) {
    if ([self rejectIfNoClient:reject]) return;
    if (![messageIds isKindOfClass:[NSArray class]]) {
        TdLibRejectInvalidInput(reject, @"messageIds must be an array");
        return;
    }
    NSDictionary *request = @{
        @"@type": @"getMessages",
        @"chat_id": @((long long)chatId),
        @"message_ids": messageIds
    };
    [self sendTdLibRequest:request resolve:resolve reject:reject];
}

// ==================== Comments ====================

RCT_EXPORT_METHOD(addComment:(double)chatId
                  threadId:(double)threadId
                  replyToMessageId:(double)replyToMessageId
                  text:(NSString *)text
                  resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject) {
    if ([self rejectIfNoClient:reject]) return;
    if (!TdLibNonEmptyString(text)) {
        TdLibRejectInvalidInput(reject, @"text must be a non-empty string");
        return;
    }
    NSMutableDictionary *request = [@{
        @"@type": @"sendMessage",
        @"chat_id": @((long long)chatId),
        @"input_message_content": @{
            @"@type": @"inputMessageText",
            @"text": @{
                @"@type": @"formattedText",
                @"text": text
            },
            @"clear_draft": @YES
        }
    } mutableCopy];

    if (threadId != 0) {
        request[@"topic_id"] = @{@"@type": @"messageTopicForum", @"forum_topic_id": @((int)threadId)};
    }

    if (replyToMessageId > 0) {
        request[@"reply_to"] = @{
            @"@type": @"inputMessageReplyToMessage",
            @"message_id": @((long long)replyToMessageId)
        };
    }

    [self sendTdLibRequest:request resolve:resolve reject:reject];
}

RCT_EXPORT_METHOD(addChannelComment:(double)chatId
                  messageThreadId:(double)messageThreadId
                  replyToMessageId:(double)replyToMessageId
                  text:(NSString *)text
                  resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject) {
    if ([self rejectIfNoClient:reject]) return;
    if (messageThreadId <= 0) {
        reject(@"ADD_CHANNEL_COMMENT_ERROR", @"messageThreadId must be a positive message thread id", nil);
        return;
    }
    if (!TdLibNonEmptyString(text)) {
        TdLibRejectInvalidInput(reject, @"text must be a non-empty string");
        return;
    }

    NSMutableDictionary *request = [@{
        @"@type": @"sendMessage",
        @"chat_id": @((long long)chatId),
        @"topic_id": @{
            @"@type": @"messageTopicThread",
            @"message_thread_id": @((long long)messageThreadId)
        },
        @"input_message_content": @{
            @"@type": @"inputMessageText",
            @"text": @{
                @"@type": @"formattedText",
                @"text": text
            },
            @"clear_draft": @YES
        }
    } mutableCopy];

    if (replyToMessageId > 0) {
        request[@"reply_to"] = @{
            @"@type": @"inputMessageReplyToMessage",
            @"message_id": @((long long)replyToMessageId)
        };
    }

    [self sendTdLibRequest:request resolve:resolve reject:reject];
}

RCT_EXPORT_METHOD(deleteComment:(double)chatId
                  messageId:(double)messageId
                  resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject) {
    NSDictionary *request = @{
        @"@type": @"deleteMessages",
        @"chat_id": @((long long)chatId),
        @"message_ids": @[@((long long)messageId)],
        @"revoke": @YES
    };
    [self sendTdLibRequest:request resolve:^(id result) {
        resolve(@(YES));
    } reject:reject];
}

RCT_EXPORT_METHOD(deleteMessages:(double)chatId
                  messageIds:(NSArray *)messageIds
                  revoke:(BOOL)revoke
                  resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject) {
    if ([self rejectIfNoClient:reject]) return;
    if (![messageIds isKindOfClass:[NSArray class]]) {
        TdLibRejectInvalidInput(reject, @"messageIds must be an array");
        return;
    }
    NSDictionary *request = @{
        @"@type": @"deleteMessages",
        @"chat_id": @((long long)chatId),
        @"message_ids": messageIds,
        @"revoke": @(revoke)
    };
    [self sendTdLibRequest:request resolve:^(id result) {
        resolve(@(YES));
    } reject:reject];
}

// ==================== Reactions ====================

RCT_EXPORT_METHOD(addMessageReaction:(double)chatId
                  messageId:(double)messageId
                  emoji:(NSString *)emoji
                  resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject) {
    if ([self rejectIfNoClient:reject]) return;
    if (!TdLibNonBlankString(emoji)) {
        TdLibRejectInvalidInput(reject, @"emoji must be a non-empty string");
        return;
    }
    NSDictionary *request = @{
        @"@type": @"addMessageReaction",
        @"chat_id": @((long long)chatId),
        @"message_id": @((long long)messageId),
        @"reaction_type": @{
            @"@type": @"reactionTypeEmoji",
            @"emoji": emoji
        },
        @"is_big": @NO,
        @"update_recent_reactions": @NO
    };
    [self sendTdLibRequest:request resolve:^(id result) {
        resolve(@"Reaction added successfully");
    } reject:reject];
}

RCT_EXPORT_METHOD(removeMessageReaction:(double)chatId
                  messageId:(double)messageId
                  emoji:(NSString *)emoji
                  resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject) {
    if ([self rejectIfNoClient:reject]) return;
    if (!TdLibNonBlankString(emoji)) {
        TdLibRejectInvalidInput(reject, @"emoji must be a non-empty string");
        return;
    }
    NSDictionary *request = @{
        @"@type": @"removeMessageReaction",
        @"chat_id": @((long long)chatId),
        @"message_id": @((long long)messageId),
        @"reaction_type": @{
            @"@type": @"reactionTypeEmoji",
            @"emoji": emoji
        }
    };
    [self sendTdLibRequest:request resolve:^(id result) {
        resolve(@"Reaction removed successfully");
    } reject:reject];
}

RCT_EXPORT_METHOD(getAddedReactions:(double)chatId
                  messageId:(double)messageId
                  resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject) {
    NSDictionary *request = @{
        @"@type": @"getMessageAddedReactions",
        @"chat_id": @((long long)chatId),
        @"message_id": @((long long)messageId),
        @"offset": @"",
        @"limit": @50
    };
    [self sendTdLibRequestWithRawResult:request resolve:resolve reject:reject];
}

// ==================== Media Messages ====================

// Sends `content` with sendMessage, adding the plain-text caption and the
// reply as sendMessage does. Resolves with TDLib's Message JSON (the pending
// message; updateMessageSendSucceeded follows when the upload is done).
- (void)sendMediaMessage:(double)chatId
                 content:(NSMutableDictionary *)content
                 caption:(NSString *)caption
        replyToMessageId:(double)replyToMessageId
                 resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject {
    if (caption.length > 0) {
        content[@"caption"] = TdLibFormattedText(caption);
    }
    NSMutableDictionary *request = [@{
        @"@type": @"sendMessage",
        @"chat_id": @((long long)chatId),
        @"input_message_content": content
    } mutableCopy];
    if (replyToMessageId > 0) {
        request[@"reply_to"] = @{
            @"@type": @"inputMessageReplyToMessage",
            @"message_id": @((long long)replyToMessageId)
        };
    }
    [self sendTdLibRequest:request resolve:resolve reject:reject];
}

RCT_EXPORT_METHOD(sendPhoto:(double)chatId
                  path:(NSString *)path
                  options:(NSDictionary *)options
                  resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject) {
    if ([self rejectIfNoClient:reject]) return;
    if (!TdLibNonEmptyString(path)) {
        TdLibRejectInvalidInput(reject, @"path must be a non-empty string");
        return;
    }
    NSDictionary *opts = TdLibOptions(options, reject);
    if (!opts) return;
    NSString *caption;
    double replyToMessageId, width, height;
    BOOL hasSpoiler;
    if (!TdLibOptionString(opts, @"caption", &caption, reject) ||
        !TdLibOptionNumber(opts, @"replyToMessageId", 0, &replyToMessageId, reject) ||
        !TdLibOptionNumber(opts, @"width", 0, &width, reject) ||
        !TdLibOptionNumber(opts, @"height", 0, &height, reject) ||
        !TdLibOptionBool(opts, @"hasSpoiler", NO, &hasSpoiler, reject)) {
        return;
    }
    NSMutableDictionary *content = [@{
        @"@type": @"inputMessagePhoto",
        @"photo": @{
            @"@type": @"inputPhoto",
            @"photo": TdLibLocalFile(path),
            @"width": @(TdLibInt(width)),
            @"height": @(TdLibInt(height))
        },
        @"has_spoiler": @(hasSpoiler)
    } mutableCopy];
    [self sendMediaMessage:chatId content:content caption:caption
          replyToMessageId:replyToMessageId resolve:resolve reject:reject];
}

RCT_EXPORT_METHOD(sendVideo:(double)chatId
                  path:(NSString *)path
                  options:(NSDictionary *)options
                  resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject) {
    if ([self rejectIfNoClient:reject]) return;
    if (!TdLibNonEmptyString(path)) {
        TdLibRejectInvalidInput(reject, @"path must be a non-empty string");
        return;
    }
    NSDictionary *opts = TdLibOptions(options, reject);
    if (!opts) return;
    NSString *caption;
    double replyToMessageId, duration, width, height;
    BOOL supportsStreaming, hasSpoiler;
    if (!TdLibOptionString(opts, @"caption", &caption, reject) ||
        !TdLibOptionNumber(opts, @"replyToMessageId", 0, &replyToMessageId, reject) ||
        !TdLibOptionNumber(opts, @"duration", 0, &duration, reject) ||
        !TdLibOptionNumber(opts, @"width", 0, &width, reject) ||
        !TdLibOptionNumber(opts, @"height", 0, &height, reject) ||
        !TdLibOptionBool(opts, @"supportsStreaming", NO, &supportsStreaming, reject) ||
        !TdLibOptionBool(opts, @"hasSpoiler", NO, &hasSpoiler, reject)) {
        return;
    }
    NSMutableDictionary *content = [@{
        @"@type": @"inputMessageVideo",
        @"video": @{
            @"@type": @"inputVideo",
            @"video": TdLibLocalFile(path),
            @"duration": @(TdLibInt(duration)),
            @"width": @(TdLibInt(width)),
            @"height": @(TdLibInt(height)),
            @"supports_streaming": @(supportsStreaming)
        },
        @"has_spoiler": @(hasSpoiler)
    } mutableCopy];
    [self sendMediaMessage:chatId content:content caption:caption
          replyToMessageId:replyToMessageId resolve:resolve reject:reject];
}

RCT_EXPORT_METHOD(sendDocument:(double)chatId
                  path:(NSString *)path
                  options:(NSDictionary *)options
                  resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject) {
    if ([self rejectIfNoClient:reject]) return;
    if (!TdLibNonEmptyString(path)) {
        TdLibRejectInvalidInput(reject, @"path must be a non-empty string");
        return;
    }
    NSDictionary *opts = TdLibOptions(options, reject);
    if (!opts) return;
    NSString *caption;
    double replyToMessageId;
    BOOL disableContentTypeDetection;
    if (!TdLibOptionString(opts, @"caption", &caption, reject) ||
        !TdLibOptionNumber(opts, @"replyToMessageId", 0, &replyToMessageId, reject) ||
        !TdLibOptionBool(opts, @"disableContentTypeDetection", NO, &disableContentTypeDetection, reject)) {
        return;
    }
    NSMutableDictionary *content = [@{
        @"@type": @"inputMessageDocument",
        @"document": @{
            @"@type": @"inputDocument",
            @"document": TdLibLocalFile(path),
            @"disable_content_type_detection": @(disableContentTypeDetection)
        }
    } mutableCopy];
    [self sendMediaMessage:chatId content:content caption:caption
          replyToMessageId:replyToMessageId resolve:resolve reject:reject];
}

RCT_EXPORT_METHOD(sendVoiceNote:(double)chatId
                  path:(NSString *)path
                  options:(NSDictionary *)options
                  resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject) {
    if ([self rejectIfNoClient:reject]) return;
    if (!TdLibNonEmptyString(path)) {
        TdLibRejectInvalidInput(reject, @"path must be a non-empty string");
        return;
    }
    NSDictionary *opts = TdLibOptions(options, reject);
    if (!opts) return;
    NSString *caption;
    double replyToMessageId, duration;
    if (!TdLibOptionString(opts, @"caption", &caption, reject) ||
        !TdLibOptionNumber(opts, @"replyToMessageId", 0, &replyToMessageId, reject) ||
        !TdLibOptionNumber(opts, @"duration", 0, &duration, reject)) {
        return;
    }
    // No waveform: TDLib shows a flat one.
    NSMutableDictionary *content = [@{
        @"@type": @"inputMessageVoiceNote",
        @"voice_note": @{
            @"@type": @"inputVoiceNote",
            @"voice_note": TdLibLocalFile(path),
            @"duration": @(TdLibInt(duration))
        }
    } mutableCopy];
    [self sendMediaMessage:chatId content:content caption:caption
          replyToMessageId:replyToMessageId resolve:resolve reject:reject];
}

// Resolves with TDLib's Messages JSON (the pending messages). TDLib itself
// rejects albums that mix documents or audio with other types.
RCT_EXPORT_METHOD(sendMessageAlbum:(double)chatId
                  items:(NSArray *)items
                  options:(NSDictionary *)options
                  resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject) {
    if ([self rejectIfNoClient:reject]) return;
    if (![items isKindOfClass:[NSArray class]] || items.count < 2 || items.count > 10) {
        TdLibRejectInvalidInput(reject, @"items must be an array of 2 to 10 objects");
        return;
    }
    NSMutableArray<NSDictionary *> *contents = [NSMutableArray arrayWithCapacity:items.count];
    for (NSUInteger i = 0; i < items.count; i++) {
        NSDictionary *content = TdLibAlbumItemContent(items[i], i, reject);
        if (!content) return;
        [contents addObject:content];
    }
    NSDictionary *opts = TdLibOptions(options, reject);
    if (!opts) return;
    double replyToMessageId;
    if (!TdLibOptionNumber(opts, @"replyToMessageId", 0, &replyToMessageId, reject)) return;
    NSMutableDictionary *request = [@{
        @"@type": @"sendMessageAlbum",
        @"chat_id": @((long long)chatId),
        @"input_message_contents": contents
    } mutableCopy];
    if (replyToMessageId > 0) {
        request[@"reply_to"] = @{
            @"@type": @"inputMessageReplyToMessage",
            @"message_id": @((long long)replyToMessageId)
        };
    }
    [self sendTdLibRequest:request resolve:resolve reject:reject];
}

// ==================== Editing and Forwarding ====================

RCT_EXPORT_METHOD(editMessageText:(double)chatId
                  messageId:(double)messageId
                  text:(NSString *)text
                  resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject) {
    if ([self rejectIfNoClient:reject]) return;
    if (!TdLibNonEmptyString(text)) {
        TdLibRejectInvalidInput(reject, @"text must be a non-empty string");
        return;
    }
    NSDictionary *request = @{
        @"@type": @"editMessageText",
        @"chat_id": @((long long)chatId),
        @"message_id": @((long long)messageId),
        @"input_message_content": @{
            @"@type": @"inputMessageText",
            @"text": TdLibFormattedText(text)
        }
    };
    [self sendTdLibRequest:request resolve:resolve reject:reject];
}

RCT_EXPORT_METHOD(editMessageCaption:(double)chatId
                  messageId:(double)messageId
                  caption:(NSString *)caption
                  resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject) {
    if ([self rejectIfNoClient:reject]) return;
    if (!TdLibString(caption)) {
        TdLibRejectInvalidInput(reject, @"caption must be a string");
        return;
    }
    NSMutableDictionary *request = [@{
        @"@type": @"editMessageCaption",
        @"chat_id": @((long long)chatId),
        @"message_id": @((long long)messageId)
    } mutableCopy];
    // TDLib removes the caption when it is null, so "" leaves it out.
    if (caption.length > 0) {
        request[@"caption"] = TdLibFormattedText(caption);
    }
    [self sendTdLibRequest:request resolve:resolve reject:reject];
}

RCT_EXPORT_METHOD(forwardMessages:(double)chatId
                  fromChatId:(double)fromChatId
                  messageIds:(NSArray *)messageIds
                  options:(NSDictionary *)options
                  resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject) {
    if ([self rejectIfNoClient:reject]) return;
    if (![messageIds isKindOfClass:[NSArray class]] || messageIds.count == 0) {
        TdLibRejectInvalidInput(reject, @"messageIds must be a non-empty array of numbers");
        return;
    }
    NSMutableArray<NSNumber *> *ids = [NSMutableArray arrayWithCapacity:messageIds.count];
    for (id messageId in messageIds) {
        if (![messageId isKindOfClass:[NSNumber class]] || TdLibIsBoolean(messageId)) {
            TdLibRejectInvalidInput(reject, @"messageIds must be a non-empty array of numbers");
            return;
        }
        [ids addObject:@([messageId longLongValue])];
    }
    NSDictionary *opts = TdLibOptions(options, reject);
    if (!opts) return;
    BOOL sendCopy, removeCaption;
    if (!TdLibOptionBool(opts, @"sendCopy", NO, &sendCopy, reject) ||
        !TdLibOptionBool(opts, @"removeCaption", NO, &removeCaption, reject)) {
        return;
    }
    // TDLib wants the ids in increasing order and answers in the same order.
    NSDictionary *request = @{
        @"@type": @"forwardMessages",
        @"chat_id": @((long long)chatId),
        @"from_chat_id": @((long long)fromChatId),
        @"message_ids": ids,
        @"send_copy": @(sendCopy),
        @"remove_caption": @(removeCaption)
    };
    [self sendTdLibRequest:request resolve:resolve reject:reject];
}

// ==================== Pins and Chat Actions ====================

RCT_EXPORT_METHOD(pinChatMessage:(double)chatId
                  messageId:(double)messageId
                  options:(NSDictionary *)options
                  resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject) {
    if ([self rejectIfNoClient:reject]) return;
    NSDictionary *opts = TdLibOptions(options, reject);
    if (!opts) return;
    BOOL disableNotification, onlyForSelf;
    if (!TdLibOptionBool(opts, @"disableNotification", NO, &disableNotification, reject) ||
        !TdLibOptionBool(opts, @"onlyForSelf", NO, &onlyForSelf, reject)) {
        return;
    }
    NSDictionary *request = @{
        @"@type": @"pinChatMessage",
        @"chat_id": @((long long)chatId),
        @"message_id": @((long long)messageId),
        @"disable_notification": @(disableNotification),
        @"only_for_self": @(onlyForSelf)
    };
    [self sendTdLibRequest:request resolve:^(id result) {
        resolve(@YES);
    } reject:reject];
}

RCT_EXPORT_METHOD(unpinChatMessage:(double)chatId
                  messageId:(double)messageId
                  resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject) {
    if ([self rejectIfNoClient:reject]) return;
    NSDictionary *request = @{
        @"@type": @"unpinChatMessage",
        @"chat_id": @((long long)chatId),
        @"message_id": @((long long)messageId)
    };
    [self sendTdLibRequest:request resolve:^(id result) {
        resolve(@YES);
    } reject:reject];
}

RCT_EXPORT_METHOD(sendChatAction:(double)chatId
                  action:(NSString *)action
                  resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject) {
    if ([self rejectIfNoClient:reject]) return;
    NSString *name = TdLibString(action);
    NSDictionary *chatAction = name ? TdLibChatAction(name) : nil;
    if (!chatAction) {
        TdLibRejectInvalidInput(reject, [NSString stringWithFormat:@"action must be one of: %@",
                                         [TdLibChatActionNames() componentsJoinedByString:@", "]]);
        return;
    }
    NSDictionary *request = @{
        @"@type": @"sendChatAction",
        @"chat_id": @((long long)chatId),
        @"action": chatAction
    };
    [self sendTdLibRequest:request resolve:^(id result) {
        resolve(@YES);
    } reject:reject];
}

// ==================== Search ====================

RCT_EXPORT_METHOD(searchChatMessages:(double)chatId
                  query:(NSString *)query
                  options:(NSDictionary *)options
                  resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject) {
    if ([self rejectIfNoClient:reject]) return;
    // An empty query is valid, for example with a filter to list media.
    if (!TdLibIsMissing(query) && !TdLibString(query)) {
        TdLibRejectInvalidInput(reject, @"query must be a string");
        return;
    }
    NSDictionary *opts = TdLibOptions(options, reject);
    if (!opts) return;
    NSString *filterName;
    double fromMessageId, offset, limit;
    if (!TdLibOptionNumber(opts, @"fromMessageId", 0, &fromMessageId, reject) ||
        !TdLibOptionNumber(opts, @"offset", 0, &offset, reject) ||
        !TdLibOptionNumber(opts, @"limit", 50, &limit, reject) ||
        !TdLibOptionString(opts, @"filter", &filterName, reject)) {
        return;
    }
    NSString *filterType = nil;
    if (filterName) {
        filterType = TdLibSearchMessagesFilterType(filterName);
        if (!filterType) {
            TdLibRejectInvalidInput(reject, @"options.filter must be a SearchMessagesFilter name, such as photo or searchMessagesFilterPhoto");
            return;
        }
    }
    NSMutableDictionary *request = [@{
        @"@type": @"searchChatMessages",
        @"chat_id": @((long long)chatId),
        @"query": TdLibString(query) ?: @"",
        @"from_message_id": @((long long)fromMessageId),
        @"offset": @(TdLibInt(offset)),
        @"limit": @(TdLibInt(MAX(1, MIN(limit, 100))))
    } mutableCopy];
    if (filterType) {
        request[@"filter"] = @{@"@type": filterType};
    }
    [self sendTdLibRequest:request resolve:resolve reject:reject];
}

// ==================== Forum Topics ====================

RCT_EXPORT_METHOD(getForumTopics:(double)chatId
                  options:(NSDictionary *)options
                  resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject) {
    if ([self rejectIfNoClient:reject]) return;
    NSDictionary *opts = TdLibOptions(options, reject);
    if (!opts) return;
    NSString *query;
    double limit, offsetDate, offsetMessageId, offsetForumTopicId;
    if (!TdLibOptionString(opts, @"query", &query, reject) ||
        !TdLibOptionNumber(opts, @"limit", 100, &limit, reject) ||
        !TdLibOptionNumber(opts, @"offsetDate", 0, &offsetDate, reject) ||
        !TdLibOptionNumber(opts, @"offsetMessageId", 0, &offsetMessageId, reject) ||
        !TdLibOptionNumber(opts, @"offsetForumTopicId", 0, &offsetForumTopicId, reject)) {
        return;
    }
    NSDictionary *request = @{
        @"@type": @"getForumTopics",
        @"chat_id": @((long long)chatId),
        @"query": query ?: @"",
        @"icon_custom_emoji_id": @0,
        @"exclude_open": @NO,
        @"exclude_closed": @NO,
        @"offset_date": @(TdLibInt(offsetDate)),
        @"offset_message_id": @((long long)offsetMessageId),
        @"offset_forum_topic_id": @(TdLibInt(offsetForumTopicId)),
        @"limit": @(TdLibInt(MAX(1, MIN(limit, 100))))
    };
    [self sendTdLibRequest:request resolve:resolve reject:reject];
}

RCT_EXPORT_METHOD(getForumTopicHistory:(double)chatId
                  forumTopicId:(double)forumTopicId
                  options:(NSDictionary *)options
                  resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject) {
    if ([self rejectIfNoClient:reject]) return;
    NSDictionary *opts = TdLibOptions(options, reject);
    if (!opts) return;
    double fromMessageId, offset, limit;
    if (!TdLibOptionNumber(opts, @"fromMessageId", 0, &fromMessageId, reject) ||
        !TdLibOptionNumber(opts, @"offset", 0, &offset, reject) ||
        !TdLibOptionNumber(opts, @"limit", 50, &limit, reject)) {
        return;
    }
    NSDictionary *request = @{
        @"@type": @"getForumTopicHistory",
        @"chat_id": @((long long)chatId),
        @"forum_topic_id": @(TdLibInt(forumTopicId)),
        @"from_message_id": @((long long)fromMessageId),
        @"offset": @(TdLibInt(offset)),
        @"limit": @(TdLibInt(MAX(1, MIN(limit, 100))))
    };
    [self sendTdLibRequest:request resolve:resolve reject:reject];
}

RCT_EXPORT_METHOD(createForumTopic:(double)chatId
                  name:(NSString *)name
                  options:(NSDictionary *)options
                  resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject) {
    if ([self rejectIfNoClient:reject]) return;
    if (!TdLibNonBlankString(name)) {
        TdLibRejectInvalidInput(reject, @"name must be a non-empty string");
        return;
    }
    NSDictionary *opts = TdLibOptions(options, reject);
    if (!opts) return;
    double iconColor;
    if (!TdLibOptionNumber(opts, @"iconColor", -1, &iconColor, reject)) return;
    NSMutableDictionary *request = [@{
        @"@type": @"createForumTopic",
        @"chat_id": @((long long)chatId),
        @"name": name,
        @"is_name_implicit": @NO
    } mutableCopy];
    // Without iconColor the icon is left out and Telegram picks the color.
    if (!TdLibIsMissing(opts[@"iconColor"])) {
        if (![TdLibForumTopicColors() containsObject:@(iconColor)]) {
            TdLibRejectInvalidInput(reject, @"options.iconColor must be one of 0x6FB9F0, 0xFFD67E, 0xCB86DB, 0x8EEE98, 0xFF93B2, 0xFB6F5F");
            return;
        }
        request[@"icon"] = @{
            @"@type": @"forumTopicIcon",
            @"color": @((int)iconColor),
            @"custom_emoji_id": @0
        };
    }
    [self sendTdLibRequest:request resolve:resolve reject:reject];
}

// ==================== Members ====================

RCT_EXPORT_METHOD(getChatAdministrators:(double)chatId
                  resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject) {
    if ([self rejectIfNoClient:reject]) return;
    [self sendTdLibRequest:@{@"@type": @"getChatAdministrators", @"chat_id": @((long long)chatId)}
                   resolve:resolve reject:reject];
}

// Takes the supergroup id, as getSupergroup does, not the chat id.
RCT_EXPORT_METHOD(getSupergroupMembers:(double)supergroupId
                  options:(NSDictionary *)options
                  resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject) {
    if ([self rejectIfNoClient:reject]) return;
    NSDictionary *opts = TdLibOptions(options, reject);
    if (!opts) return;
    NSString *filterName, *query;
    double offset, limit;
    if (!TdLibOptionString(opts, @"filter", &filterName, reject) ||
        !TdLibOptionString(opts, @"query", &query, reject) ||
        !TdLibOptionNumber(opts, @"offset", 0, &offset, reject) ||
        !TdLibOptionNumber(opts, @"limit", 200, &limit, reject)) {
        return;
    }
    NSDictionary *filter = TdLibSupergroupMembersFilter(filterName ?: @"recent", query);
    if (!filter) {
        TdLibRejectInvalidInput(reject, [NSString stringWithFormat:@"options.filter must be one of: %@",
                                         [TdLibSupergroupMembersFilterNames() componentsJoinedByString:@", "]]);
        return;
    }
    NSDictionary *request = @{
        @"@type": @"getSupergroupMembers",
        @"supergroup_id": @((long long)supergroupId),
        @"filter": filter,
        @"offset": @(TdLibInt(offset)),
        @"limit": @(TdLibInt(MAX(1, MIN(limit, 200))))
    };
    [self sendTdLibRequest:request resolve:resolve reject:reject];
}

// ==================== Message Links ====================

RCT_EXPORT_METHOD(getMessageLink:(double)chatId
                  messageId:(double)messageId
                  options:(NSDictionary *)options
                  resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject) {
    if ([self rejectIfNoClient:reject]) return;
    NSDictionary *opts = TdLibOptions(options, reject);
    if (!opts) return;
    double mediaTimestamp;
    BOOL forAlbum, inMessageThread;
    if (!TdLibOptionNumber(opts, @"mediaTimestamp", 0, &mediaTimestamp, reject) ||
        !TdLibOptionBool(opts, @"forAlbum", NO, &forAlbum, reject) ||
        !TdLibOptionBool(opts, @"inMessageThread", NO, &inMessageThread, reject)) {
        return;
    }
    NSDictionary *request = @{
        @"@type": @"getMessageLink",
        @"chat_id": @((long long)chatId),
        @"message_id": @((long long)messageId),
        @"media_timestamp": @(TdLibInt(mediaTimestamp)),
        @"checklist_task_id": @0,
        @"poll_option_id": @"",
        @"for_album": @(forAlbum),
        @"in_message_thread": @(inMessageThread)
    };
    [self sendTdLibRequest:request resolve:resolve reject:reject];
}

RCT_EXPORT_METHOD(getMessageLinkInfo:(NSString *)url
                  resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject) {
    if ([self rejectIfNoClient:reject]) return;
    if (!TdLibNonEmptyString(url)) {
        TdLibRejectInvalidInput(reject, @"url must be a non-empty string");
        return;
    }
    [self sendTdLibRequest:@{@"@type": @"getMessageLinkInfo", @"url": url} resolve:resolve reject:reject];
}

// ==================== Notifications ====================

// Changes only the mute time: reads the chat's current notification
// settings and keeps every other field as it is.
// 0 unmutes; TDLib treats more than 366 days as forever.
RCT_EXPORT_METHOD(muteChat:(double)chatId
                  muteForSeconds:(double)muteForSeconds
                  resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject) {
    if ([self rejectIfNoClient:reject]) return;
    if (!isfinite(muteForSeconds) || muteForSeconds < 0) {
        TdLibRejectInvalidInput(reject, @"muteForSeconds must be a finite number >= 0");
        return;
    }
    // Both requests go to the client this call started on.
    NSUInteger generation = [self currentClientGeneration];
    NSNumber *chatIdNumber = @((long long)chatId);
    NSNumber *muteFor = @(TdLibInt(muteForSeconds));
    [self sendTdLibRequest:@{@"@type": @"getChat", @"chat_id": chatIdNumber}
                   timeout:kTdLibRequestTimeoutSeconds
                generation:generation
                   resolve:^(id result) {
        NSDictionary *chat = TdLibParseJSON(TdLibString(result));
        id current = chat[@"notification_settings"];
        if (![current isKindOfClass:[NSDictionary class]]) {
            reject(@"MUTE_CHAT_EXCEPTION", @"Chat has no notification settings", nil);
            return;
        }
        NSMutableDictionary *settings = [current mutableCopy];
        settings[@"use_default_mute_for"] = @NO;
        settings[@"mute_for"] = muteFor;
        NSDictionary *request = @{
            @"@type": @"setChatNotificationSettings",
            @"chat_id": chatIdNumber,
            @"notification_settings": settings
        };
        [self sendTdLibRequest:request
                       timeout:kTdLibRequestTimeoutSeconds
                    generation:generation
                       resolve:^(id setResult) {
            resolve(@YES);
        } reject:reject];
    } reject:reject];
}

// ==================== User Operations ====================

RCT_EXPORT_METHOD(getUserProfile:(double)userId
                  resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject) {
    [self sendTdLibRequest:@{@"@type": @"getUser", @"user_id": @((long long)userId)} resolve:resolve reject:reject];
}

RCT_EXPORT_METHOD(getUserFull:(double)userId
                  resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject) {
    [self sendTdLibRequest:@{@"@type": @"getUserFullInfo", @"user_id": @((long long)userId)} resolve:resolve reject:reject];
}

RCT_EXPORT_METHOD(getUserProfilePhotos:(double)userId
                  offset:(NSInteger)offset
                  limit:(NSInteger)limit
                  resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject) {
    NSDictionary *request = @{
        @"@type": @"getUserProfilePhotos",
        @"user_id": @((long long)userId),
        @"offset": @(offset),
        @"limit": @(limit)
    };
    [self sendTdLibRequest:request resolve:resolve reject:reject];
}

RCT_EXPORT_METHOD(getUsersCompat:(NSArray *)userIds
                  resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject) {
    // Check the client first: the per-user requests below drop their
    // rejections, so without this a missing client looked like "no users".
    if ([self rejectIfNoClient:reject]) return;
    if (![userIds isKindOfClass:[NSArray class]]) {
        TdLibRejectInvalidInput(reject, @"userIds must be an array");
        return;
    }
    for (id userId in userIds) {
        if (![userId isKindOfClass:[NSNumber class]]) {
            TdLibRejectInvalidInput(reject, @"userIds must contain only numbers");
            return;
        }
    }
    if (userIds.count == 0) {
        resolve(@"[]");
        return;
    }

    NSUInteger count = userIds.count;
    NSMutableArray *results = [[NSMutableArray alloc] initWithCapacity:count];
    for (NSUInteger i = 0; i < count; i++) {
        [results addObject:[NSNull null]];
    }
    dispatch_group_t group = dispatch_group_create();

    for (NSUInteger i = 0; i < count; i++) {
        dispatch_group_enter(group);
        NSUInteger index = i;
        [self sendTdLibRequest:@{@"@type": @"getUser", @"user_id": @([userIds[i] longLongValue])}
                       resolve:^(id result) {
            @synchronized (results) {
                if (result) results[index] = result;
            }
            dispatch_group_leave(group);
        } reject:^(NSString *code, NSString *message, NSError *error) {
            dispatch_group_leave(group);
        }];
    }

    dispatch_group_notify(group, dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSMutableArray *ordered = [NSMutableArray new];
        for (id item in results) {
            if (item != [NSNull null]) {
                [ordered addObject:item];
            }
        }
        NSString *json = [NSString stringWithFormat:@"[%@]", [ordered componentsJoinedByString:@","]];
        resolve(json);
    });
}

// ==================== File Operations ====================

RCT_EXPORT_METHOD(downloadFile:(NSInteger)fileId
                  options:(NSDictionary *)options
                  resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject) {
    if ([self rejectIfNoClient:reject]) return;
    NSDictionary *opts = TdLibOptions(options, reject);
    if (!opts) return;
    double priority, offset, limit;
    BOOL synchronous;
    if (!TdLibOptionNumber(opts, @"priority", 1, &priority, reject) ||
        !TdLibOptionBool(opts, @"synchronous", YES, &synchronous, reject) ||
        !TdLibOptionNumber(opts, @"offset", 0, &offset, reject) ||
        !TdLibOptionNumber(opts, @"limit", 0, &limit, reject)) {
        return;
    }
    if (priority < 1 || priority > 32) {
        TdLibRejectInvalidInput(reject, @"options.priority must be between 1 and 32");
        return;
    }
    NSDictionary *request = @{
        @"@type": @"downloadFile",
        @"file_id": @(fileId),
        @"priority": @((int)priority),
        @"offset": @((long long)offset),
        @"limit": @((long long)limit),
        @"synchronous": @(synchronous)
    };
    // A synchronous download answers only when the file is done, which can
    // take longer than the usual request timeout. Android waits too. An
    // asynchronous one answers at once with the File; progress comes as
    // updateFile on tdlib-update.
    [self sendTdLibRequestWithRawResult:request
                                timeout:synchronous ? kTdLibNoTimeout : kTdLibRequestTimeoutSeconds
                                resolve:resolve
                                 reject:reject];
}

RCT_EXPORT_METHOD(downloadFileByRemoteId:(NSString *)remoteId
                  resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject) {
    if ([self rejectIfNoClient:reject]) return;
    if (!TdLibNonBlankString(remoteId)) {
        TdLibRejectInvalidInput(reject, @"remoteId must be a non-empty string");
        return;
    }
    NSDictionary *getFileRequest = @{
        @"@type": @"getRemoteFile",
        @"remote_file_id": remoteId
    };
    [self sendTdLibRequest:getFileRequest resolve:^(id result) {
        NSDictionary *fileDict = TdLibParseJSON(result);
        NSNumber *fileId = [fileDict[@"id"] isKindOfClass:[NSNumber class]] ? fileDict[@"id"] : nil;
        if (fileId) {
            NSDictionary *downloadRequest = @{
                @"@type": @"downloadFile",
                @"file_id": fileId,
                @"priority": @1,
                @"offset": @0,
                @"limit": @0,
                @"synchronous": @YES
            };
            // No timeout, as in downloadFile.
            [self sendTdLibRequestWithRawResult:downloadRequest timeout:kTdLibNoTimeout resolve:resolve reject:reject];
        } else {
            reject(@"RESOLVE_FAILED", @"Could not resolve file by remote id", nil);
        }
    } reject:reject];
}

RCT_EXPORT_METHOD(cancelDownloadFile:(NSInteger)fileId
                  onlyIfPending:(BOOL)onlyIfPending
                  resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject) {
    NSDictionary *request = @{
        @"@type": @"cancelDownloadFile",
        @"file_id": @(fileId),
        @"only_if_pending": @(onlyIfPending)
    };
    [self sendTdLibRequestWithRawResult:request resolve:resolve reject:reject];
}

RCT_EXPORT_METHOD(cancelDownloadByRemoteId:(NSString *)remoteFileId
                  onlyIfPending:(BOOL)onlyIfPending
                  resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject) {
    if ([self rejectIfNoClient:reject]) return;
    if (!TdLibNonBlankString(remoteFileId)) {
        TdLibRejectInvalidInput(reject, @"remoteFileId must be a non-empty string");
        return;
    }
    NSDictionary *getFileRequest = @{
        @"@type": @"getRemoteFile",
        @"remote_file_id": remoteFileId
    };
    [self sendTdLibRequest:getFileRequest resolve:^(id result) {
        NSDictionary *fileDict = TdLibParseJSON(result);
        NSNumber *fileId = [fileDict[@"id"] isKindOfClass:[NSNumber class]] ? fileDict[@"id"] : nil;
        if (fileId && [fileId intValue] != 0) {
            NSDictionary *cancelRequest = @{
                @"@type": @"cancelDownloadFile",
                @"file_id": fileId,
                @"only_if_pending": @(onlyIfPending)
            };
            [self sendTdLibRequest:cancelRequest resolve:^(id cancelResult) {
                resolve(@{
                    @"raw": cancelResult ?: @"",
                    @"tdFileId": fileId,
                    @"remoteFileId": remoteFileId
                });
            } reject:reject];
        } else {
            resolve(@{
                @"raw": result ?: @"",
                @"error": @"NO_TD_FILE_ID",
                @"message": @"GetRemoteFile returned file with id=0; cannot cancel by tdFileId."
            });
        }
    } reject:reject];
}

RCT_EXPORT_METHOD(getFile:(NSInteger)fileId
                  resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject) {
    [self sendTdLibRequestWithRawResult:@{@"@type": @"getFile", @"file_id": @(fileId)}
                                resolve:resolve reject:reject];
}

// ==================== Options ====================

RCT_EXPORT_METHOD(getOption:(NSString *)name
                  resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject) {
    if ([self rejectIfNoClient:reject]) return;
    if (!TdLibNonBlankString(name)) {
        TdLibRejectInvalidInput(reject, @"name must be a non-empty string");
        return;
    }
    [self sendTdLibRequest:@{@"@type": @"getOption", @"name": name} resolve:^(id result) {
        NSDictionary *dict = TdLibParseJSON(result);
        NSString *type = TdLibString(dict[@"@type"]);

        if ([type isEqualToString:@"optionValueString"]) {
            resolve(dict[@"value"]);
        } else if ([type isEqualToString:@"optionValueInteger"]) {
            resolve([NSString stringWithFormat:@"%@", dict[@"value"]]);
        } else if ([type isEqualToString:@"optionValueBoolean"]) {
            // NSNumber booleans print as 1/0; Android resolves "true"/"false".
            resolve([dict[@"value"] boolValue] ? @"true" : @"false");
        } else if ([type isEqualToString:@"optionValueEmpty"]) {
            resolve(nil);
        } else {
            resolve(result);
        }
    } reject:reject];
}

RCT_EXPORT_METHOD(setOption:(NSString *)name
                  value:(NSDictionary *)value
                  resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject) {
    if ([self rejectIfNoClient:reject]) return;
    if (!TdLibNonBlankString(name)) {
        TdLibRejectInvalidInput(reject, @"name must be a non-empty string");
        return;
    }
    if (![value isKindOfClass:[NSDictionary class]]) {
        TdLibRejectInvalidInput(reject, @"value must be an object with type and value");
        return;
    }
    NSString *type = TdLibString(value[@"type"]);
    id rawValue = value[@"value"];
    NSMutableDictionary *optionValue = [NSMutableDictionary new];

    if ([type isEqualToString:@"string"]) {
        if (!TdLibString(rawValue)) {
            TdLibRejectInvalidInput(reject, @"value.value must be a string");
            return;
        }
        optionValue[@"@type"] = @"optionValueString";
        optionValue[@"value"] = rawValue;
    } else if ([type isEqualToString:@"integer"]) {
        if (![rawValue isKindOfClass:[NSNumber class]]) {
            TdLibRejectInvalidInput(reject, @"value.value must be a number");
            return;
        }
        optionValue[@"@type"] = @"optionValueInteger";
        // Whole number, as Android's (long) cast does.
        optionValue[@"value"] = @([rawValue longLongValue]);
    } else if ([type isEqualToString:@"boolean"]) {
        if (![rawValue isKindOfClass:[NSNumber class]]) {
            TdLibRejectInvalidInput(reject, @"value.value must be a boolean");
            return;
        }
        optionValue[@"@type"] = @"optionValueBoolean";
        // Serialize as JSON true/false even if JS passed 1/0.
        optionValue[@"value"] = @([rawValue boolValue]);
    } else if ([type isEqualToString:@"empty"]) {
        optionValue[@"@type"] = @"optionValueEmpty";
    } else {
        reject(@"INVALID_OPTION_TYPE", @"type must be one of: string, integer, boolean, empty", nil);
        return;
    }

    NSDictionary *request = @{
        @"@type": @"setOption",
        @"name": name,
        @"value": optionValue
    };
    [self sendTdLibRequest:request resolve:^(id result) {
        resolve(@"Option set successfully");
    } reject:reject];
}

// ==================== Utilities ====================

RCT_EXPORT_METHOD(echoToJs:(NSDictionary *)message) {
    // Always emit, as Android and the update events do.
    NSDictionary *event = @{
        @"type": @"EchoFromObjC",
        @"payload": message ?: @{}
    };
    [self sendEventWithName:@"tdlib-update" body:event];
}

- (std::shared_ptr<facebook::react::TurboModule>)getTurboModule:
    (const facebook::react::ObjCTurboModule::InitParams &)params {
    return std::make_shared<facebook::react::NativeTdLibSpecJSI>(params);
}

@end
