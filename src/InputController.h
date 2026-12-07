#import <Cocoa/Cocoa.h>
#import <InputMethodKit/InputMethodKit.h>

#import "ConversionEngine.h"

@class PinyinCandidateRows;

// The three input modes the right-Command key cycles through, in cycle order
// (each value one step further than the previous): intelligent English ->
// pinyin (skipped unless the enablePinyinInput preference is on) ->
// traditional English.
typedef NS_ENUM(NSInteger, InputMode) {
    InputModeHallelujahEnglish = 0, // intelligent English candidates
    InputModePinyin = 1,            // Rime-driven Chinese composition
    InputModeRawEnglish = 2,        // keys pass straight through to the app
};

@interface InputController : IMKInputController {
    NSString *_composedBuffer;
    NSMutableString *_originalBuffer;
    NSArray<NSString *> *_candidates;
    InputMode _inputMode;
    NSUInteger _rimeSession;   // RimeSessionId, 0 when no session yet
    NSInteger _panelHighlight; // highlighted candidate row
    // Row model the pinyin panel rows came from; nil outside pinyin mode. Its
    // rows are _candidates; it owns where the raw-input row sits.
    PinyinCandidateRows *_pinyinRows;
    BOOL _hasPinyinMarkedText;
    BOOL _rightCommandPressedAlone;
}

- (void)showIMEPreferences:(id)sender;
- (void)clickAbout:(id)sender;
- (void)clickUpgrade:(id)sender;

@end
