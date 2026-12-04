#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import "PCUnityKeyboardAssertionHandler.h"

#define DuplicateKeyboardMessage @"[KeyboardDelegate Initialize] called after creating keyboard"

static id keyboard;
static NSString *const priorException = @"TestPreviousAssertionHandler";

/// Fail the current test process, including checks made from a worker thread.
static void check(BOOL condition, NSString *message) {
    if (!condition) {
        fprintf(stderr, "FAIL: %s\n", message.UTF8String);
        exit(1);
    }
}

/// Exercise the assertion followed by the allocation guard used by Unity's iOS keyboard.
static void initializeKeyboard(id receiver, SEL selector) {
    if (keyboard) {
        [NSAssertionHandler.currentHandler handleFailureInMethod:selector object:receiver
            file:@"/Classes/UI/Keyboard.mm" lineNumber:250 description:DuplicateKeyboardMessage];
    }
    if (!keyboard) { keyboard = [NSObject new]; }
}

@protocol UnityKeyboard
+ (void)Initialize;
@end

/// Register the simulated Unity class on demand to test either framework load order.
static Class<UnityKeyboard> registerKeyboard(void) {
    Class cls = objc_allocateClassPair(NSObject.class, "KeyboardDelegate", 0);
    check(cls != Nil, @"allocate KeyboardDelegate");
    check(class_addMethod(object_getClass(cls), @selector(Initialize), (IMP)initializeKeyboard, "v@:"),
          @"add Initialize");
    objc_registerClassPair(cls);
    return (Class<UnityKeyboard>)cls;
}

/// Require an exception with the exact name and message produced by the original handler.
static void expectFailure(NSString *name, NSString *reason, void (^action)(void)) {
    @try {
        action();
    } @catch (NSException *exception) {
        check([exception.name isEqualToString:name] && [exception.reason isEqualToString:reason],
              [NSString stringWithFormat:@"Unexpected exception: %@", exception]);
        return;
    }
    check(NO, [NSString stringWithFormat:@"Assertion swallowed: %@", reason]);
}

@interface PriorHandler : NSAssertionHandler
@property (nonatomic, strong) NSArray *location;
@end

@implementation PriorHandler

/// Record method metadata and surface the fully formatted reason as an exception.
- (void)handleFailureInMethod:(SEL)sel object:(id)object file:(NSString *)file
                  lineNumber:(NSInteger)line description:(NSString *)format, ... {
    self.location = @[NSStringFromSelector(sel), object, file, @(line)];
    va_list args;
    va_start(args, format);
    NSString *reason = format ? [[NSString alloc] initWithFormat:format arguments:args] : @"<nil>";
    va_end(args);
    @throw [NSException exceptionWithName:priorException reason:reason userInfo:nil];
}

/// Record function metadata so the test also verifies NSCAssert forwarding.
- (void)handleFailureInFunction:(NSString *)function file:(NSString *)file
                    lineNumber:(NSInteger)line description:(NSString *)format, ... {
    self.location = @[function, file, @(line)];
    va_list args;
    va_start(args, format);
    NSString *reason = format ? [[NSString alloc] initWithFormat:format arguments:args] : @"<nil>";
    va_end(args);
    @throw [NSException exceptionWithName:priorException reason:reason userInfo:nil];
}
@end

/// Vary one part of the duplicate assertion at a time and check prior-handler forwarding.
static void checkForwarding(Class cls, PriorHandler *prior) {
    id instance = [cls new];
    for (NSArray *input in @[
        @[NSObject.class, @"Initialize", @"Keyboard.mm"],
        @[instance, @"Initialize", @"Keyboard.mm"],
        @[cls, @"initialize", @"Keyboard.mm"],
        @[cls, @"Initialize", @"Other.mm"],
    ]) {
        expectFailure(priorException, DuplicateKeyboardMessage, ^{
            [NSAssertionHandler.currentHandler handleFailureInMethod:NSSelectorFromString(input[1])
                object:input[0] file:input[2] lineNumber:99 description:DuplicateKeyboardMessage];
        });
        check([prior.location isEqual:@[input[1], input[0], input[2], @99]], @"method metadata changed");
    }
    expectFailure(priorException, @"unexpected keyboard state 9 (100%)", ^{
        [NSAssertionHandler.currentHandler handleFailureInMethod:@selector(Initialize) object:cls
            file:@"Keyboard.mm" lineNumber:251 description:@"unexpected %@ state %d (100%%)", @"keyboard", 9];
    });
    expectFailure(priorException, @"<nil>", ^{
        [NSAssertionHandler.currentHandler handleFailureInMethod:@selector(Initialize) object:cls
            file:@"Keyboard.mm" lineNumber:251 description:nil];
    });
    expectFailure(priorException, @"expected 7 items", ^{
        [NSAssertionHandler.currentHandler handleFailureInFunction:@"load" file:@"Game.mm"
            lineNumber:23 description:@"expected %d %@", 7, @"items"];
    });
    check([prior.location isEqual:@[@"load", @"Game.mm", @23]], @"function metadata changed");
}

/// A worker thread's default assertion handler must still reject the same duplicate.
static void checkWorker(Class<UnityKeyboard> cls) {
    dispatch_semaphore_t finished = dispatch_semaphore_create(0);
    [NSThread detachNewThreadWithBlock:^{
        @autoreleasepool {
            expectFailure(NSInternalInconsistencyException, DuplicateKeyboardMessage, ^{ [cls Initialize]; });
            dispatch_semaphore_signal(finished);
        }
    }];
    check(dispatch_semaphore_wait(finished, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC)) == 0,
          @"worker did not finish");
}

/// Run one opt-in and class-load ordering scenario in an isolated process.
int main(int argc, char **argv) {
    @autoreleasepool {
        check(argc == 2, @"expected a mode");
        NSString *mode = @(argv[1]);
        check([@[@"disabled", @"early", @"late"] containsObject:mode], @"unknown mode");
        BOOL enabled = ![mode isEqualToString:@"disabled"];
        PriorHandler *prior = [PriorHandler new];
        NSThread.currentThread.threadDictionary[NSAssertionHandlerKey] = prior;
        Class<UnityKeyboard> cls = [mode isEqualToString:@"early"] ? registerKeyboard() : Nil;
        if (enabled) {
            PCInstallUnityKeyboardAssertionHandler();
            NSAssertionHandler *installed = NSAssertionHandler.currentHandler;
            PCInstallUnityKeyboardAssertionHandler();
            check(installed == NSAssertionHandler.currentHandler, @"installed twice");
        }
        if (!cls) { cls = registerKeyboard(); }
        [cls Initialize];
        id firstKeyboard = keyboard;
        check(firstKeyboard != nil, @"keyboard was never created");
        if (enabled) {
            [cls Initialize];
            check(firstKeyboard == keyboard, @"existing keyboard was replaced");
            checkForwarding(cls, prior);
            checkWorker(cls);
        } else {
            expectFailure(priorException, DuplicateKeyboardMessage, ^{ [cls Initialize]; });
        }
        printf("PASS %s\n", argv[1]);
    }
    return 0;
}
