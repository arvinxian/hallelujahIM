#import "InputController.h"
#import "RimeEngine.h"
#import <Carbon/Carbon.h>
#import <XCTest/XCTest.h>

extern NSUserDefaults *preference;

@interface InputFieldClient : NSObject
@property(nonatomic, strong) NSTextView *view;
@property(nonatomic) NSUInteger insertions;
@property(nonatomic) NSUInteger marks;
@property(nonatomic) BOOL suppliesGeometry;
@property(nonatomic) BOOL ignoresMarkedText;
@end

@implementation InputFieldClient
- (instancetype)init {
    self = [super init];
    if (self) {
        _view = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 300, 50)];
    }
    return self;
}

- (void)overrideKeyboardWithKeyboardNamed:(NSString *)layout {
}

- (void)setMarkedText:(id)text selectionRange:(NSRange)selection replacementRange:(NSRange)replacement {
    self.marks++;
    if (self.ignoresMarkedText) {
        return;
    }
    [self.view setMarkedText:text selectedRange:selection replacementRange:replacement];
}

- (void)insertText:(id)text replacementRange:(NSRange)replacement {
    self.insertions++;
    [self.view insertText:text replacementRange:replacement];
}

- (NSDictionary *)attributesForCharacterIndex:(NSUInteger)index lineHeightRectangle:(NSRect *)rect {
    if (!self.suppliesGeometry) {
        [NSException raise:NSRangeException format:@"Caret unavailable"];
    }
    *rect = NSMakeRect(100, 100, 0, 20);
    return @{};
}
@end

@interface TestInputController : XCTestCase
@property(nonatomic, strong) NSUserDefaults *savedPreference;
@property(nonatomic, strong) InputController *controller;
@property(nonatomic, strong) InputFieldClient *field;
@end

@implementation TestInputController
- (void)setUp {
    self.savedPreference = preference;
    preference = [[NSUserDefaults alloc] initWithSuiteName:@"TestInputController"];
    [preference setVolatileDomain:@{@"enablePinyinInput" : @YES, @"commitWordWithSpace" : @YES, @"pinyinRawInputCandidatePosition" : @2}
                          forName:NSArgumentDomain];
    self.field = [InputFieldClient new];
    self.field.suppliesGeometry = YES;
    self.controller = [InputController new];
    [self.controller activateServer:self.field];
}

- (void)tearDown {
    [self.controller deactivateServer:self.field];
    preference = self.savedPreference;
}

- (BOOL)type:(NSString *)characters key:(unsigned short)key {
    NSEvent *event = [NSEvent keyEventWithType:NSEventTypeKeyDown
                                      location:NSZeroPoint
                                 modifierFlags:0
                                     timestamp:0
                                  windowNumber:0
                                       context:nil
                                    characters:characters
                   charactersIgnoringModifiers:characters
                                     isARepeat:NO
                                       keyCode:key];
    return [self.controller handleEvent:event client:self.field];
}

- (void)testFocusLossCommitsMarkedTextExactlyOnce {
    self.field.view.string = @"before old after";
    self.field.view.selectedRange = NSMakeRange(7, 3);
    self.field.suppliesGeometry = NO;
    XCTAssertTrue([self type:@"N" key:kVK_ANSI_N]);
    XCTAssertTrue([self type:@"o" key:kVK_ANSI_O]);
    XCTAssertEqual(self.field.marks, 2U);
    XCTAssertTrue(self.field.view.hasMarkedText);
    [self.controller deactivateServer:self.field];
    [self.controller commitComposition:self.field];
    XCTAssertEqual(self.field.insertions, 1U);
    XCTAssertEqualObjects(self.field.view.string, @"before No after");
    XCTAssertFalse(self.field.view.hasMarkedText);
}

- (void)testIdleFieldKeepsItsSelection {
    self.field.view.string = @"selected";
    self.field.view.selectedRange = NSMakeRange(0, 8);
    XCTAssertFalse([self type:@"" key:kVK_ANSI_A]);
    XCTAssertFalse([self type:@"Ł" key:kVK_ANSI_L]);
    XCTAssertFalse([self type:@"" key:kVK_Escape]);
    [self.controller commitComposition:self.field];
    XCTAssertEqual(self.field.insertions, 0U);
    XCTAssertEqualObjects(self.field.view.string, @"selected");
}

- (void)testFieldThatOnlyAcceptsCommittedText {
    self.field.ignoresMarkedText = YES;
    XCTAssertTrue([self type:@"x" key:kVK_ANSI_X]);
    XCTAssertEqualObjects(self.field.view.string, @"");
    XCTAssertTrue([self type:@" " key:kVK_Space]);
    XCTAssertEqualObjects(self.field.view.string, @"x ");
    XCTAssertEqual(self.field.insertions, 1U);
}

- (void)tapRightCommand {
    for (NSNumber *modifier in @[ @(NSEventModifierFlagCommand), @0 ]) {
        NSEvent *event = [NSEvent keyEventWithType:NSEventTypeFlagsChanged
                                          location:NSZeroPoint
                                     modifierFlags:modifier.unsignedIntegerValue
                                         timestamp:0
                                      windowNumber:0
                                           context:nil
                                        characters:@""
                       charactersIgnoringModifiers:@""
                                         isARepeat:NO
                                           keyCode:kVK_RightCommand];
        [self.controller handleEvent:event client:self.field];
    }
}

- (void)testPinyinCommitCancellationAndRawMode {
    NSString *data = [NSBundle.mainBundle.sharedSupportPath stringByAppendingPathComponent:@"rime-data"];
    NSString *userDir = [NSTemporaryDirectory() stringByAppendingPathComponent:@"hallelujah-rime-tests"];
    [[RimeEngine sharedEngine] startWithSharedDataDir:data userDataDir:userDir];
    [self tapRightCommand];
    XCTAssertTrue([self type:@"n" key:kVK_ANSI_N]);
    XCTAssertTrue([self type:@"" key:kVK_Escape]);
    XCTAssertEqualObjects(self.field.view.string, @"");
    XCTAssertTrue([self type:@"n" key:kVK_ANSI_N]);
    XCTAssertTrue([self type:@"i" key:kVK_ANSI_I]);
    XCTAssertTrue([self type:@"\r" key:kVK_Return]);
    XCTAssertEqualObjects(self.field.view.string, @"你");
    XCTAssertFalse(self.field.view.hasMarkedText);
    XCTAssertTrue([self type:@"n" key:kVK_ANSI_N]);
    [self tapRightCommand];
    XCTAssertEqualObjects(self.field.view.string, @"你n");
    XCTAssertFalse([self type:@"x" key:kVK_ANSI_X]);
}

- (void)testCancelAndRepeat {
    for (NSNumber *key in @[ @(kVK_Delete), @(kVK_Escape) ]) {
        XCTAssertTrue([self type:@"a" key:kVK_ANSI_A]);
        XCTAssertTrue([self type:@"" key:key.unsignedShortValue]);
        XCTAssertFalse(self.field.view.hasMarkedText);
        XCTAssertEqualObjects(self.field.view.string, @"");
    }
    XCTAssertTrue([self type:@"a" key:kVK_ANSI_A]);
    XCTAssertTrue([self type:@"\r" key:kVK_Return]);
    XCTAssertEqualObjects(self.field.view.string, @"a");
}

@end
