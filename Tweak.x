#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import "ZTOFilterManager.h"
#import "ZTOConfigUI.h"

static const void *kZTOTaskContextKey = &kZTOTaskContextKey;

@interface ZTOInterceptedTaskContext : NSObject
@property (nonatomic, strong) NSURL *requestURL;
@property (nonatomic, strong, nullable) NSData *requestBodyData;
@property (nonatomic, strong) NSMutableData *accumulatedData;
@property (nonatomic, assign) BOOL hasCompletionHandler;
@property (nonatomic, assign) BOOL didComplete;
@end

@implementation ZTOInterceptedTaskContext
- (instancetype)init {
    self = [super init];
    if (self) {
        _accumulatedData = [NSMutableData data];
    }
    return self;
}
@end

#pragma mark - Runtime Swizzling Helpers

static BOOL ClassOwnsSelector(Class cls, SEL sel) {
    if (!cls || !sel) return NO;
    unsigned int count = 0;
    Method *methods = class_copyMethodList(cls, &count);
    BOOL owned = NO;
    for (unsigned int i = 0; i < count; i++) {
        if (method_getName(methods[i]) == sel) {
            owned = YES;
            break;
        }
    }
    if (methods) free(methods);
    return owned;
}

static Class FindSelectorOwner(Class cls, SEL sel) {
    Class cur = cls;
    while (cur) {
        if (ClassOwnsSelector(cur, sel)) {
            return cur;
        }
        cur = class_getSuperclass(cur);
    }
    return nil;
}

static void SwizzleInstanceMethod(Class cls, SEL origSel, IMP replacementIMP, IMP *outOrigIMP) {
    if (!cls || !ClassOwnsSelector(cls, origSel)) return;
    Method m = class_getInstanceMethod(cls, origSel);
    if (!m) return;
    *outOrigIMP = method_setImplementation(m, replacementIMP);
}

static void SwizzleClassMethod(Class cls, SEL origSel, IMP replacementIMP, IMP *outOrigIMP) {
    if (!cls) return;
    Class metaCls = object_getClass((id)cls);
    SwizzleInstanceMethod(metaCls, origSel, replacementIMP, outOrigIMP);
}

#pragma mark - Delegate Hooks (AFNetworking / Alamofire / NSURLSessionDataDelegate)

typedef void (*DidReceiveDataIMP)(id, SEL, NSURLSession *, NSURLSessionDataTask *, NSData *);
typedef void (*DidCompleteIMP)(id, SEL, NSURLSession *, NSURLSessionTask *, NSError *);

static dispatch_queue_t DelegateHookQueue(void) {
    static dispatch_queue_t q = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        q = dispatch_queue_create("com.tlsf.ztoaddressfilter.delegatehook", DISPATCH_QUEUE_SERIAL);
    });
    return q;
}

static NSMutableDictionary<NSString *, NSValue *> *OrigDidReceiveDataMap(void) {
    static NSMutableDictionary *map = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        map = [NSMutableDictionary dictionary];
    });
    return map;
}

static NSMutableDictionary<NSString *, NSValue *> *OrigDidCompleteMap(void) {
    static NSMutableDictionary *map = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        map = [NSMutableDictionary dictionary];
    });
    return map;
}

static IMP LookupOrigIMP(NSMutableDictionary<NSString *, NSValue *> *map, Class cls) {
    __block IMP found = NULL;
    dispatch_sync(DelegateHookQueue(), ^{
        Class cur = cls;
        while (cur) {
            NSValue *val = map[NSStringFromClass(cur)];
            if (val) {
                found = (IMP)[val pointerValue];
                break;
            }
            cur = class_getSuperclass(cur);
        }
    });
    return found;
}

static void hook_didReceiveData(id self, SEL _cmd, NSURLSession *session, NSURLSessionDataTask *dataTask, NSData *data) {
    DidReceiveDataIMP origIMP = (DidReceiveDataIMP)LookupOrigIMP(OrigDidReceiveDataMap(), [self class]);
    ZTOInterceptedTaskContext *ctx = dataTask ? objc_getAssociatedObject(dataTask, kZTOTaskContextKey) : nil;

    if (ctx && !ctx.hasCompletionHandler && !ctx.didComplete &&
        [self respondsToSelector:@selector(URLSession:task:didCompleteWithError:)]) {
        @synchronized(ctx) {
            if (data.length > 0) {
                [ctx.accumulatedData appendData:data];
            }
        }
        return;
    }

    if (origIMP) {
        origIMP(self, _cmd, session, dataTask, data);
    }
}

static void hook_didCompleteWithError(id self, SEL _cmd, NSURLSession *session, NSURLSessionTask *task, NSError *error) {
    DidCompleteIMP origComplete = (DidCompleteIMP)LookupOrigIMP(OrigDidCompleteMap(), [self class]);
    ZTOInterceptedTaskContext *ctx = task ? objc_getAssociatedObject(task, kZTOTaskContextKey) : nil;

    if (ctx && !ctx.hasCompletionHandler && !ctx.didComplete) {
        NSData *rawData = nil;
        @synchronized(ctx) {
            ctx.didComplete = YES;
            rawData = [ctx.accumulatedData copy];
        }
        objc_setAssociatedObject(task, kZTOTaskContextKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

        if (rawData.length > 0) {
            NSData *deliverData = rawData;
            if (!error) {
                deliverData = [[ZTOFilterManager sharedManager] processResponseData:rawData
                                                                           response:task.response
                                                                         requestURL:ctx.requestURL
                                                                        requestBody:ctx.requestBodyData];
            }
            DidReceiveDataIMP origReceive = (DidReceiveDataIMP)LookupOrigIMP(OrigDidReceiveDataMap(), [self class]);
            if (origReceive && [task isKindOfClass:[NSURLSessionDataTask class]]) {
                origReceive(self, @selector(URLSession:dataTask:didReceiveData:), session, (NSURLSessionDataTask *)task, deliverData);
            }
        }
    }

    if (origComplete) {
        origComplete(self, _cmd, session, task, error);
    }
}

static void InstallDelegateHooksForClass(Class delegateClass) {
    if (!delegateClass) return;
    SEL receiveSel = @selector(URLSession:dataTask:didReceiveData:);
    SEL completeSel = @selector(URLSession:task:didCompleteWithError:);

    if (![delegateClass instancesRespondToSelector:receiveSel] ||
        ![delegateClass instancesRespondToSelector:completeSel]) {
        return;
    }

    Class receiveOwner = FindSelectorOwner(delegateClass, receiveSel);
    Class completeOwner = FindSelectorOwner(delegateClass, completeSel);
    if (!receiveOwner || !completeOwner) return;

    dispatch_sync(DelegateHookQueue(), ^{
        NSString *receiveKey = NSStringFromClass(receiveOwner);
        if (!OrigDidReceiveDataMap()[receiveKey]) {
            Method m = class_getInstanceMethod(receiveOwner, receiveSel);
            if (m) {
                IMP orig = method_setImplementation(m, (IMP)hook_didReceiveData);
                OrigDidReceiveDataMap()[receiveKey] = [NSValue valueWithPointer:(const void *)orig];
            }
        }

        NSString *completeKey = NSStringFromClass(completeOwner);
        if (!OrigDidCompleteMap()[completeKey]) {
            Method m = class_getInstanceMethod(completeOwner, completeSel);
            if (m) {
                IMP orig = method_setImplementation(m, (IMP)hook_didCompleteWithError);
                OrigDidCompleteMap()[completeKey] = [NSValue valueWithPointer:(const void *)orig];
            }
        }
    });
}

#pragma mark - NSURLSession Task & Factory Hooks

static __thread int t_ztoTaskHookDepth = 0;

typedef NSURLSession *(*SessionCreateIMP)(id, SEL, NSURLSessionConfiguration *, id<NSURLSessionDelegate>, NSOperationQueue *);
static SessionCreateIMP orig_sessionCreate_base = NULL;
static SessionCreateIMP orig_sessionCreate_local = NULL;

static NSURLSession *hook_sessionCreate_base(Class self, SEL _cmd, NSURLSessionConfiguration *config, id<NSURLSessionDelegate> delegate, NSOperationQueue *queue) {
    if (delegate) {
        InstallDelegateHooksForClass([delegate class]);
    }
    return orig_sessionCreate_base(self, _cmd, config, delegate, queue);
}

static NSURLSession *hook_sessionCreate_local(Class self, SEL _cmd, NSURLSessionConfiguration *config, id<NSURLSessionDelegate> delegate, NSOperationQueue *queue) {
    if (delegate) {
        InstallDelegateHooksForClass([delegate class]);
    }
    return orig_sessionCreate_local(self, _cmd, config, delegate, queue);
}

static void AttachTaskContext(NSURLSessionTask *task, NSURL *url, NSData *bodyData, BOOL hasCompletion) {
    if (!task) return;
    ZTOInterceptedTaskContext *ctx = [[ZTOInterceptedTaskContext alloc] init];
    ctx.requestURL = url;
    ctx.requestBodyData = bodyData;
    ctx.hasCompletionHandler = hasCompletion;
    objc_setAssociatedObject(task, kZTOTaskContextKey, ctx, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

typedef void (^ZTODataCompletion)(NSData *, NSURLResponse *, NSError *);

static ZTODataCompletion WrapCompletionHandler(ZTODataCompletion origHandler, NSURL *reqURL, NSData *reqBody) {
    if (!origHandler) return nil;
    return ^(NSData *data, NSURLResponse *response, NSError *error) {
        NSData *outData = data;
        if (!error && data.length > 0) {
            outData = [[ZTOFilterManager sharedManager] processResponseData:data
                                                                   response:response
                                                                 requestURL:reqURL
                                                                requestBody:reqBody];
        }
        origHandler(outData, response, error);
    };
}

typedef NSURLSessionDataTask *(*DataTaskReqIMP)(id, SEL, NSURLRequest *);
typedef NSURLSessionDataTask *(*DataTaskReqCompIMP)(id, SEL, NSURLRequest *, ZTODataCompletion);
typedef NSURLSessionDataTask *(*DataTaskURLCompIMP)(id, SEL, NSURL *, ZTODataCompletion);
typedef NSURLSessionUploadTask *(*UploadTaskReqIMP)(id, SEL, NSURLRequest *, NSData *);
typedef NSURLSessionUploadTask *(*UploadTaskReqCompIMP)(id, SEL, NSURLRequest *, NSData *, ZTODataCompletion);

#define DEFINE_SESSION_HOOKS(SUFFIX) \
static DataTaskReqIMP orig_dataTask_##SUFFIX = NULL; \
static DataTaskReqCompIMP orig_dataTaskComp_##SUFFIX = NULL; \
static DataTaskURLCompIMP orig_dataTaskURLComp_##SUFFIX = NULL; \
static UploadTaskReqIMP orig_uploadTask_##SUFFIX = NULL; \
static UploadTaskReqCompIMP orig_uploadTaskComp_##SUFFIX = NULL; \
\
static NSURLSessionDataTask *hook_dataTask_##SUFFIX(NSURLSession *self, SEL _cmd, NSURLRequest *request) { \
    ZTOFilterManager *mgr = [ZTOFilterManager sharedManager]; \
    if (t_ztoTaskHookDepth == 0 && request && ![ZTOFilterManager isInternalRequest:request] && [mgr shouldInterceptURL:request.URL]) { \
        NSData *bodyData = nil; \
        request = [mgr prepareRequestForTracking:request overrideBody:nil outBodyData:&bodyData]; \
        t_ztoTaskHookDepth++; \
        NSURLSessionDataTask *task = orig_dataTask_##SUFFIX(self, _cmd, request); \
        t_ztoTaskHookDepth--; \
        AttachTaskContext(task, request.URL, bodyData, NO); \
        return task; \
    } \
    return orig_dataTask_##SUFFIX(self, _cmd, request); \
} \
\
static NSURLSessionDataTask *hook_dataTaskComp_##SUFFIX(NSURLSession *self, SEL _cmd, NSURLRequest *request, ZTODataCompletion completionHandler) { \
    ZTOFilterManager *mgr = [ZTOFilterManager sharedManager]; \
    if (t_ztoTaskHookDepth == 0 && request && ![ZTOFilterManager isInternalRequest:request] && [mgr shouldInterceptURL:request.URL]) { \
        NSData *bodyData = nil; \
        request = [mgr prepareRequestForTracking:request overrideBody:nil outBodyData:&bodyData]; \
        BOOL hasComp = (completionHandler != nil); \
        ZTODataCompletion wrapped = hasComp ? WrapCompletionHandler(completionHandler, request.URL, bodyData) : nil; \
        t_ztoTaskHookDepth++; \
        NSURLSessionDataTask *task = orig_dataTaskComp_##SUFFIX(self, _cmd, request, wrapped); \
        t_ztoTaskHookDepth--; \
        AttachTaskContext(task, request.URL, bodyData, hasComp); \
        return task; \
    } \
    return orig_dataTaskComp_##SUFFIX(self, _cmd, request, completionHandler); \
} \
\
static NSURLSessionDataTask *hook_dataTaskURLComp_##SUFFIX(NSURLSession *self, SEL _cmd, NSURL *url, ZTODataCompletion completionHandler) { \
    ZTOFilterManager *mgr = [ZTOFilterManager sharedManager]; \
    if (t_ztoTaskHookDepth == 0 && url && [mgr shouldInterceptURL:url]) { \
        BOOL hasComp = (completionHandler != nil); \
        ZTODataCompletion wrapped = hasComp ? WrapCompletionHandler(completionHandler, url, nil) : nil; \
        t_ztoTaskHookDepth++; \
        NSURLSessionDataTask *task = orig_dataTaskURLComp_##SUFFIX(self, _cmd, url, wrapped); \
        t_ztoTaskHookDepth--; \
        AttachTaskContext(task, url, nil, hasComp); \
        return task; \
    } \
    return orig_dataTaskURLComp_##SUFFIX(self, _cmd, url, completionHandler); \
} \
\
static NSURLSessionUploadTask *hook_uploadTask_##SUFFIX(NSURLSession *self, SEL _cmd, NSURLRequest *request, NSData *bodyData) { \
    ZTOFilterManager *mgr = [ZTOFilterManager sharedManager]; \
    if (t_ztoTaskHookDepth == 0 && request && ![ZTOFilterManager isInternalRequest:request] && [mgr shouldInterceptURL:request.URL]) { \
        NSData *trackedBody = nil; \
        request = [mgr prepareRequestForTracking:request overrideBody:bodyData outBodyData:&trackedBody]; \
        t_ztoTaskHookDepth++; \
        NSURLSessionUploadTask *task = orig_uploadTask_##SUFFIX(self, _cmd, request, bodyData); \
        t_ztoTaskHookDepth--; \
        AttachTaskContext(task, request.URL, trackedBody, NO); \
        return task; \
    } \
    return orig_uploadTask_##SUFFIX(self, _cmd, request, bodyData); \
} \
\
static NSURLSessionUploadTask *hook_uploadTaskComp_##SUFFIX(NSURLSession *self, SEL _cmd, NSURLRequest *request, NSData *bodyData, ZTODataCompletion completionHandler) { \
    ZTOFilterManager *mgr = [ZTOFilterManager sharedManager]; \
    if (t_ztoTaskHookDepth == 0 && request && ![ZTOFilterManager isInternalRequest:request] && [mgr shouldInterceptURL:request.URL]) { \
        NSData *trackedBody = nil; \
        request = [mgr prepareRequestForTracking:request overrideBody:bodyData outBodyData:&trackedBody]; \
        BOOL hasComp = (completionHandler != nil); \
        ZTODataCompletion wrapped = hasComp ? WrapCompletionHandler(completionHandler, request.URL, trackedBody) : nil; \
        t_ztoTaskHookDepth++; \
        NSURLSessionUploadTask *task = orig_uploadTaskComp_##SUFFIX(self, _cmd, request, bodyData, wrapped); \
        t_ztoTaskHookDepth--; \
        AttachTaskContext(task, request.URL, trackedBody, hasComp); \
        return task; \
    } \
    return orig_uploadTaskComp_##SUFFIX(self, _cmd, request, bodyData, completionHandler); \
} \
\
static void InstallSessionHooks_##SUFFIX(Class cls) { \
    if (!cls) return; \
    SwizzleInstanceMethod(cls, @selector(dataTaskWithRequest:), (IMP)hook_dataTask_##SUFFIX, (IMP *)&orig_dataTask_##SUFFIX); \
    SwizzleInstanceMethod(cls, @selector(dataTaskWithRequest:completionHandler:), (IMP)hook_dataTaskComp_##SUFFIX, (IMP *)&orig_dataTaskComp_##SUFFIX); \
    SwizzleInstanceMethod(cls, @selector(dataTaskWithURL:completionHandler:), (IMP)hook_dataTaskURLComp_##SUFFIX, (IMP *)&orig_dataTaskURLComp_##SUFFIX); \
    SwizzleInstanceMethod(cls, @selector(uploadTaskWithRequest:fromData:), (IMP)hook_uploadTask_##SUFFIX, (IMP *)&orig_uploadTask_##SUFFIX); \
    SwizzleInstanceMethod(cls, @selector(uploadTaskWithRequest:fromData:completionHandler:), (IMP)hook_uploadTaskComp_##SUFFIX, (IMP *)&orig_uploadTaskComp_##SUFFIX); \
}

DEFINE_SESSION_HOOKS(base)
DEFINE_SESSION_HOOKS(local)
DEFINE_SESSION_HOOKS(nscf)

#pragma mark - NSURLConnection Fallback Hooks

typedef void (*ConnAsyncIMP)(id, SEL, NSURLRequest *, NSOperationQueue *, void (^)(NSURLResponse *, NSData *, NSError *));
typedef NSData *(*ConnSyncIMP)(id, SEL, NSURLRequest *, NSURLResponse **, NSError **);

static ConnAsyncIMP orig_connAsync = NULL;
static ConnSyncIMP orig_connSync = NULL;

static void hook_connAsync(Class self, SEL _cmd, NSURLRequest *request, NSOperationQueue *queue, void (^handler)(NSURLResponse *, NSData *, NSError *)) {
    ZTOFilterManager *mgr = [ZTOFilterManager sharedManager];
    if (request && ![ZTOFilterManager isInternalRequest:request] && [mgr shouldInterceptURL:request.URL]) {
        NSData *bodyData = nil;
        request = [mgr prepareRequestForTracking:request overrideBody:nil outBodyData:&bodyData];
        NSURL *reqURL = request.URL;
        void (^wrapped)(NSURLResponse *, NSData *, NSError *) = handler ? ^(NSURLResponse *resp, NSData *data, NSError *err) {
            NSData *outData = data;
            if (!err && data.length > 0) {
                outData = [mgr processResponseData:data response:resp requestURL:reqURL requestBody:bodyData];
            }
            handler(resp, outData, err);
        } : nil;
        orig_connAsync(self, _cmd, request, queue, wrapped);
        return;
    }
    orig_connAsync(self, _cmd, request, queue, handler);
}

static NSData *hook_connSync(Class self, SEL _cmd, NSURLRequest *request, NSURLResponse *__autoreleasing *response, NSError *__autoreleasing *error) {
    ZTOFilterManager *mgr = [ZTOFilterManager sharedManager];
    if (request && ![ZTOFilterManager isInternalRequest:request] && [mgr shouldInterceptURL:request.URL]) {
        NSData *bodyData = nil;
        request = [mgr prepareRequestForTracking:request overrideBody:nil outBodyData:&bodyData];
        __autoreleasing NSURLResponse *localResp = nil;
        __autoreleasing NSError *localErr = nil;
        NSURLResponse *__autoreleasing *respPtr = response ? response : &localResp;
        NSError *__autoreleasing *errPtr = error ? error : &localErr;
        NSData *data = orig_connSync(self, _cmd, request, respPtr, errPtr);
        NSURLResponse *actualResp = *respPtr;
        NSError *actualErr = *errPtr;
        if (!actualErr && data.length > 0) {
            return [mgr processResponseData:data response:actualResp requestURL:request.URL requestBody:bodyData];
        }
        return data;
    }
    return orig_connSync(self, _cmd, request, response, error);
}

#pragma mark - UIViewController Page Tracking (Show Entry Only on 有发未派)

typedef void (*ViewDidAppearIMP)(id, SEL, BOOL);
static ViewDidAppearIMP orig_viewDidAppear = NULL;

static void hook_viewDidAppear(UIViewController *self, SEL _cmd, BOOL animated) {
    if (orig_viewDidAppear) {
        orig_viewDidAppear(self, _cmd, animated);
    }
    [ZTOConfigUI handleViewControllerDidAppear:self];
}

%ctor {
    @autoreleasepool {
        [ZTOFilterManager sharedManager];

        Class sessionCls = [NSURLSession class];
        Class localCls = NSClassFromString(@"__NSURLSessionLocal");
        Class nscfCls = NSClassFromString(@"__NSCFURLSession");

        SwizzleClassMethod(sessionCls, @selector(sessionWithConfiguration:delegate:delegateQueue:), (IMP)hook_sessionCreate_base, (IMP *)&orig_sessionCreate_base);
        SwizzleClassMethod(localCls, @selector(sessionWithConfiguration:delegate:delegateQueue:), (IMP)hook_sessionCreate_local, (IMP *)&orig_sessionCreate_local);

        InstallSessionHooks_base(sessionCls);
        InstallSessionHooks_local(localCls);
        InstallSessionHooks_nscf(nscfCls);

        Class connCls = [NSURLConnection class];
        SwizzleClassMethod(connCls, @selector(sendAsynchronousRequest:queue:completionHandler:), (IMP)hook_connAsync, (IMP *)&orig_connAsync);
        SwizzleClassMethod(connCls, @selector(sendSynchronousRequest:returningResponse:error:), (IMP)hook_connSync, (IMP *)&orig_connSync);

        SwizzleInstanceMethod([UIViewController class], @selector(viewDidAppear:), (IMP)hook_viewDidAppear, (IMP *)&orig_viewDidAppear);

        [ZTOConfigUI installFloatingEntry];

        NSLog(@"[ZTOAddressFilter] v2.3.1 Initialized in %@", [NSBundle mainBundle].bundleIdentifier);
    }
}
