#import "InputController.h"
#import "CandidatePanel.h"
#import "InputApplicationDelegate.h"
#import "PinyinCandidateRows.h"
#import "PinyinSegmenter.h"
#import "PreferencesWindowController.h"
#import "RimeEngine.h"
#import "RimeKeymap.h"

extern CandidatePanel *sharedCandidates;
extern NSUserDefaults *preference;
extern ConversionEngine *engine;
extern RimeEngine *rimeEngine;

typedef NSInteger KeyCode;
static const KeyCode KEY_RETURN = 36, KEY_SPACE = 49, KEY_DELETE = 51, KEY_ESC = 53, KEY_ARROW_DOWN = 125, KEY_ARROW_UP = 126,
                     KEY_ARROW_LEFT = 123, KEY_ARROW_RIGHT = 124, KEY_RIGHT_COMMAND = 54;

static BOOL HasStrongChineseCandidates(NSArray<NSString *> *candidates) {
    NSUInteger strongCount = 0;
    for (NSString *candidate in candidates) {
        NSUInteger hanCount = 0;
        for (NSUInteger i = 0; i < candidate.length; i++) {
            unichar c = [candidate characterAtIndex:i];
            if (c >= 0x4e00 && c <= 0x9fff) {
                hanCount++;
            }
        }
        if (hanCount >= 2 && ++strongCount >= 2) {
            return YES;
        }
    }
    return NO;
}

@interface InputController () <CandidatePanelDelegate>

@end

@implementation InputController

- (NSUInteger)recognizedEvents:(id)sender {
    return NSEventMaskKeyDown | NSEventMaskFlagsChanged;
}

- (BOOL)handleEvent:(NSEvent *)event client:(id)sender {
    NSEventModifierFlags modifiers = event.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask;
    if (event.type == NSEventTypeFlagsChanged) {
        BOOL rightCommand = event.keyCode == KEY_RIGHT_COMMAND;
        BOOL released = rightCommand && _rightCommandPressedAlone && !(modifiers & NSEventModifierFlagCommand);
        _rightCommandPressedAlone = rightCommand && (modifiers & ~NSEventModifierFlagCapsLock) == NSEventModifierFlagCommand;
        if (released) {
            [self cycleInputMode:sender];
        }
        return NO;
    }
    _rightCommandPressedAlone = NO;
    if (event.type != NSEventTypeKeyDown || _inputMode == InputModeRawEnglish || (modifiers & NSEventModifierFlagCommand)) {
        return NO;
    }
    if (_inputMode == InputModePinyin) {
        return [self onRimeKeyEvent:event client:sender];
    }
    if (modifiers & (NSEventModifierFlagOption | NSEventModifierFlagControl)) {
        return NO;
    }
    return [self onKeyEvent:event client:sender];
}

- (void)cycleInputMode:(id)sender {
    [self commitComposition:sender];
    InputMode next = (InputMode)((_inputMode + 1) % 3);
    if (next == InputModePinyin && ![preference boolForKey:@"enablePinyinInput"]) {
        next = InputModeRawEnglish;
    }
    _inputMode = next;
}

// Pinyin mode: Rime drives the composition; the candidate panel mirrors each
// page of Chinese candidates with the raw input spliced in at the configured
// candidate position (PinyinCandidateRows owns the row model).
- (BOOL)onRimeKeyEvent:(NSEvent *)event client:(id)sender {

    if (_rimeSession == 0 || ![rimeEngine sessionAlive:(RimeSessionId)_rimeSession]) {
        _rimeSession = [rimeEngine createSession];
    }
    if (_rimeSession == 0) {
        return NO;
    }

    // Candidate selection and up/down navigation are owned by the input
    // method, not Rime: digits pick a row, space commits the highlighted row,
    // arrows move the highlight. Rime only builds the composition; the row at
    // the configured raw-input position commits the typed input, and the
    // Chinese rows commit through selectCandidateOnCurrentPage.
    NSString *rawInput = [rimeEngine rawInput:(RimeSessionId)_rimeSession];

    if (rawInput.length > 0) {
        NSString *chars = event.characters;
        if (chars.length == 1) {
            unichar ch = [chars characterAtIndex:0];
            if ([[NSCharacterSet decimalDigitCharacterSet] characterIsMember:ch] && [self onCandidateDigitKey:chars sender:sender]) {
                return YES;
            }
            if (ch == ' ' && [self commitHighlightedCandidateWithSpace:YES sender:sender]) {
                return YES;
            }
        }
        if (event.keyCode == KEY_RETURN && [self commitHighlightedCandidateWithSpace:NO sender:sender]) {
            return YES;
        }
        if ((event.keyCode == KEY_ARROW_DOWN || event.keyCode == KEY_ARROW_UP || event.keyCode == KEY_ARROW_LEFT ||
             event.keyCode == KEY_ARROW_RIGHT) &&
            [self navigateGridPanelWithKeyCode:event.keyCode sender:sender]) {
            return YES;
        }
    }

    // Pick the character to translate: with only shift/caps held, punctuation
    // keys must use the shifted character (shift+; -> ':'), because librime's
    // punctuator matches on the raw keysym and ignores the shift mask. With
    // other modifiers, non-ASCII characters (e.g. option combos) keep their
    // composed character. Mirrors Squirrel's SquirrelInputController logic.
    NSString *keyChars = event.charactersIgnoringModifiers;
    NSEventModifierFlags relevantModifiers =
        event.modifierFlags & (NSEventModifierFlagShift | NSEventModifierFlagCapsLock | NSEventModifierFlagControl |
                               NSEventModifierFlagOption | NSEventModifierFlagCommand);
    BOOL capitalModifiersOnly = (relevantModifiers & ~(NSEventModifierFlagShift | NSEventModifierFlagCapsLock)) == 0;
    if (keyChars.length > 0) {
        unichar first = [keyChars characterAtIndex:0];
        BOOL isLetter = [[NSCharacterSet letterCharacterSet] characterIsMember:first];
        if ((capitalModifiersOnly && !isLetter) || (!capitalModifiersOnly && first > 0x7f)) {
            keyChars = event.characters;
        }
    }

    int keycode = [RimeKeymap rimeKeycodeForKeyCode:event.keyCode character:keyChars modifierFlags:event.modifierFlags];
    if (keycode == RimeXK_VoidSymbol) {
        return NO;
    }
    int mask = [RimeKeymap rimeMaskForModifiers:event.modifierFlags];
    BOOL handled = [rimeEngine processKey:(RimeSessionId)_rimeSession keycode:keycode mask:mask];
    if (handled || rawInput.length > 0) {
        [self rimeUpdate:sender];
    }
    return handled;
}

// Digits pick a candidate at a selectable key position: the column within
// the active row in grid mode, the window offset in vertical mode.
- (BOOL)onCandidateDigitKey:(NSString *)chars sender:(id)sender {
    int digit = chars.intValue;
    if (digit < 1 || digit > 9) {
        return NO; // not a selectable key; let Rime/app handle the digit
    }
    NSInteger index = [sharedCandidates indexForDigit:digit];
    if (index == NSNotFound || index >= (NSInteger)_candidates.count) {
        return NO;
    }
    [self commitSelectedRow:index withSpace:YES sender:sender];
    return YES;
}

// Space commits the highlighted row (with the trailing-space preference);
// Enter commits it without a trailing space. A fresh page highlights row 0,
// which is the raw input only when it is configured as the first candidate.
// With no candidates left, hand the key back to Rime.
- (BOOL)commitHighlightedCandidateWithSpace:(BOOL)withSpace sender:(id)sender {
    if (_candidates.count == 0) {
        return NO;
    }
    NSInteger row = _panelHighlight;
    if (row < 0 || row >= (NSInteger)_candidates.count) {
        row = 0;
    }
    [self commitSelectedRow:row withSpace:withSpace sender:sender];
    return YES;
}
// Arrow-key navigation for the grid layout. The panel owns the geometry
// (5 columns per row, first down press expands, up collapses at row 0,
// left/right wrap within the active row). Arrow keys are always consumed while
// the panel is visible so the event never falls through to the client.
- (BOOL)navigateGridPanelWithKeyCode:(NSInteger)keyCode sender:(id)sender {
    if (_candidates.count == 0 || sharedCandidates.delegate != self) {
        return NO;
    }
    switch (keyCode) {
    case KEY_ARROW_LEFT:
        [sharedCandidates gridMoveLeft];
        break;
    case KEY_ARROW_RIGHT:
        [sharedCandidates gridMoveRight];
        break;
    case KEY_ARROW_UP:
        [sharedCandidates gridMoveUp];
        break;
    case KEY_ARROW_DOWN:
        [sharedCandidates gridMoveDown];
        break;
    default:
        return NO;
    }
    _panelHighlight = sharedCandidates.selectedIndex;
    if (_inputMode == InputModeHallelujahEnglish) {
        [self previewEnglishCandidate:_candidates[_panelHighlight] client:sender];
    }
    return YES;
}

- (void)previewEnglishCandidate:(NSString *)word client:(id)sender {
    _composedBuffer = [word copy];
    [sender setMarkedText:_composedBuffer selectionRange:NSMakeRange(word.length, 0) replacementRange:NSMakeRange(NSNotFound, NSNotFound)];
}

- (void)refreshEnglishComposition:(id)sender {
    [self candidates:sender];
    _panelHighlight = 0;
    [self previewEnglishCandidate:_candidates.firstObject ?: _originalBuffer client:sender];
    NSArray *annotations = [preference boolForKey:@"showTranslation"] ? [engine annotationsForWords:_candidates] : @[];
    [sharedCandidates updateCandidates:_candidates annotations:annotations atClient:sender];
}

// Commits the candidate shown on the given panel row. In pinyin mode the row
// at the configured raw-input position commits the raw input as plain text,
// English rows commit their word, and the other rows select Rime candidates
// through the row mapping owned by _pinyinRows.
- (void)commitSelectedRow:(NSInteger)row withSpace:(BOOL)withSpace sender:(id)sender {
    if (row < 0 || row >= (NSInteger)_candidates.count) {
        return;
    }
    if (_inputMode == InputModePinyin) {
        if ([_pinyinRows rowIsRawInput:row]) {
            [self commitRimeRawInput:withSpace sender:sender];
            return;
        }
        if ([_pinyinRows rowIsEnglish:row]) {
            [self commitPinyinEnglishWord:_candidates[row] withSpace:withSpace sender:sender];
            return;
        }
        [rimeEngine selectCandidateOnCurrentPage:(RimeSessionId)_rimeSession index:[_pinyinRows rimeIndexForRow:row]];
    } else {
        [self commitText:_candidates[row] withSpace:withSpace sender:sender];
        return;
    }
    [self rimeUpdate:sender];
}

- (void)commitText:(NSString *)text withSpace:(BOOL)withSpace sender:(id)sender {
    text = [text copy];
    [self reset];
    if (text.length == 0) {
        return;
    }
    if (withSpace && [preference boolForKey:@"commitWordWithSpace"]) {
        unichar firstChar = [text characterAtIndex:0];
        unichar lastChar = [text characterAtIndex:text.length - 1];
        if (![[NSCharacterSet decimalDigitCharacterSet] characterIsMember:firstChar] && lastChar != '\'') {
            text = [NSString stringWithFormat:@"%@ ", text];
        }
    }
    [sender insertText:text replacementRange:NSMakeRange(NSNotFound, NSNotFound)];
}

// Commits the raw pinyin input as plain text - the raw-input panel row.
- (void)commitRimeRawInput:(BOOL)withSpace sender:(id)sender {
    NSString *rawInput = [rimeEngine rawInput:(RimeSessionId)_rimeSession];
    [rimeEngine clearComposition:(RimeSessionId)_rimeSession];
    [self commitText:rawInput withSpace:withSpace sender:sender];
}

// Commits an English completion row of the pinyin panel - typed letters that
// cannot be complete pinyin, so the panel offers dictionary words instead.
- (void)commitPinyinEnglishWord:(NSString *)word withSpace:(BOOL)withSpace sender:(id)sender {
    [rimeEngine clearComposition:(RimeSessionId)_rimeSession];
    [self commitText:word withSpace:withSpace sender:sender];
}

// Single refresh point after every processed key: deliver pending commit,
// mirror Rime's preedit into inline marked text, and feed the candidate panel.
// The panel rows come from PinyinCandidateRows. English completions lead by
// default; strong pinyin with an abbreviated tail puts three Rime rows first.
- (void)rimeUpdate:(id)sender {
    NSString *commitText = [rimeEngine commitText:(RimeSessionId)_rimeSession];
    if (commitText.length > 0) {
        [sender insertText:commitText replacementRange:NSMakeRange(NSNotFound, NSNotFound)];
        _hasPinyinMarkedText = NO;
    }

    NSMutableArray *rimeTexts = [NSMutableArray array];
    for (RimeCandidateItem *candidate in [rimeEngine candidates:(RimeSessionId)_rimeSession]) {
        [rimeTexts addObject:candidate.text];
    }
    NSString *rawInput = [rimeEngine rawInput:(RimeSessionId)_rimeSession];
    // English rows only on the first page: they belong to the typed input, not
    // to whatever Rime page is showing. Spelling guesses have their own, lower
    // gate (five letters, see spellingSuggestionsForNonPinyinInput:) because
    // Rime's abbreviations match almost any letters, including typos.
    NSArray<NSString *> *englishCandidates = @[];
    if ([rimeEngine page:(RimeSessionId)_rimeSession] == 0) {
        englishCandidates = [engine englishCandidatesForNonPinyinInput:rawInput];
        if (englishCandidates.count == 0) {
            englishCandidates = [engine spellingSuggestionsForNonPinyinInput:rawInput];
        }
    }
    NSString *lowerInput = rawInput.lowercaseString;
    NSUInteger prefixLength = [PinyinSegmenter completePrefixLength:lowerInput];
    NSUInteger chineseLeadCount = 0;
    if (englishCandidates.count > 0 && lowerInput.length >= 4 && prefixLength >= 3 && prefixLength * 10 >= lowerInput.length * 7 &&
        [PinyinSegmenter hasPlausibleAbbreviationTail:lowerInput prefixLength:prefixLength] && HasStrongChineseCandidates(rimeTexts)) {
        chineseLeadCount = MIN((NSUInteger)3, rimeTexts.count);
    }
    _pinyinRows = [[PinyinCandidateRows alloc] initWithRawInput:rawInput
                                              englishCandidates:englishCandidates
                                                 rimeCandidates:rimeTexts
                                               chineseLeadCount:chineseLeadCount
                                              preferredPosition:[preference integerForKey:@"pinyinRawInputCandidatePosition"]];
    _candidates = _pinyinRows.rows;

    NSInteger selStart = 0, selLength = 0, caretPos = 0;
    NSString *preedit = [rimeEngine preedit:(RimeSessionId)_rimeSession selStart:&selStart selLength:&selLength caretPos:&caretPos];
    if (preedit.length == 0) {
        if (sharedCandidates.delegate == self) {
            [sharedCandidates hide];
        }
        _panelHighlight = 0;
        if (_hasPinyinMarkedText) {
            _hasPinyinMarkedText = NO;
            [sender setMarkedText:@"" selectionRange:NSMakeRange(0, 0) replacementRange:NSMakeRange(NSNotFound, NSNotFound)];
        }
        return;
    }

    _panelHighlight = 0;

    NSDictionary *rawAttrs = [self markForStyle:kTSMHiliteSelectedRawText atRange:NSMakeRange(0, preedit.length)];
    NSDictionary *convertedAttrs = [self markForStyle:kTSMHiliteConvertedText atRange:NSMakeRange(0, preedit.length)];
    NSMutableAttributedString *attrString = [[NSMutableAttributedString alloc] initWithString:preedit attributes:rawAttrs];
    if (selLength > 0) {
        [attrString setAttributes:convertedAttrs range:NSMakeRange(selStart, selLength)];
    }
    _hasPinyinMarkedText = YES;
    [sender setMarkedText:attrString selectionRange:NSMakeRange(caretPos, 0) replacementRange:NSMakeRange(NSNotFound, NSNotFound)];
    [sharedCandidates updateCandidates:_candidates annotations:@[] atClient:sender];
}

- (BOOL)onKeyEvent:(NSEvent *)event client:(id)sender {
    NSInteger keyCode = event.keyCode;
    NSString *characters = event.characters;

    if (keyCode == KEY_DELETE && _originalBuffer.length > 0) {
        [_originalBuffer deleteCharactersInRange:NSMakeRange(_originalBuffer.length - 1, 1)];
        if (_originalBuffer.length) {
            [self refreshEnglishComposition:sender];
        } else {
            [self discardEnglishComposition:sender];
        }
        return YES;
    }

    if (_originalBuffer.length && (keyCode == KEY_RETURN || keyCode == KEY_SPACE)) {
        [self commitText:_composedBuffer withSpace:keyCode == KEY_SPACE sender:sender];
        return YES;
    }
    if (keyCode == KEY_ESC && _originalBuffer.length) {
        [self discardEnglishComposition:sender];
        return YES;
    }
    if (characters.length != 1) {
        return NO;
    }
    unichar ch = [characters characterAtIndex:0];
    if ((ch >= 'a' && ch <= 'z') || (ch >= 'A' && ch <= 'Z')) {
        if (!_originalBuffer) {
            _originalBuffer = [NSMutableString new];
        }
        [_originalBuffer appendString:characters];
        [self refreshEnglishComposition:sender];
        return YES;
    }
    if (!_originalBuffer.length) {
        return NO;
    }
    if (sharedCandidates.isVisible && sharedCandidates.delegate == self) {
        if ([self navigateGridPanelWithKeyCode:keyCode sender:sender]) {
            return YES;
        }
        if (ch >= '1' && ch <= '9') {
            return [self onCandidateDigitKey:characters sender:sender];
        }
    }
    if ([[NSCharacterSet punctuationCharacterSet] characterIsMember:ch] || [[NSCharacterSet symbolCharacterSet] characterIsMember:ch]) {
        [self commitText:[_composedBuffer stringByAppendingString:characters] withSpace:NO sender:sender];
        return YES;
    }
    return NO;
}

- (void)discardEnglishComposition:(id)sender {
    [self reset];
    [sender insertText:@"" replacementRange:NSMakeRange(NSNotFound, NSNotFound)];
}

- (void)commitComposition:(id)sender {
    if (_inputMode == InputModePinyin && _rimeSession) {
        [self commitRimeRawInput:NO sender:sender];
    } else {
        [self commitText:_composedBuffer withSpace:NO sender:sender];
    }
}

- (void)reset {
    _composedBuffer = nil;
    _originalBuffer = nil;
    _candidates = nil;
    _pinyinRows = nil;
    _hasPinyinMarkedText = NO;
    _panelHighlight = 0;
    if (sharedCandidates.delegate == self) {
        [sharedCandidates hide];
    }
}

- (NSArray *)candidates:(id)sender {
    if (_inputMode != InputModePinyin) {
        _candidates = [engine getCandidates:_originalBuffer];
    }
    return _candidates;
}

- (void)candidateSelectionChanged:(NSAttributedString *)candidateString {
    if (_inputMode == InputModeHallelujahEnglish && _originalBuffer.length) {
        [self previewEnglishCandidate:candidateString.string client:self.client];
    }
}

- (void)candidatePanel:(CandidatePanel *)panel clickedIndex:(NSInteger)index {
    [self commitSelectedRow:index withSpace:YES sender:self.client];
}

- (void)candidateSelected:(NSAttributedString *)candidateString {
    if (_candidates.count) {
        [self commitSelectedRow:[_candidates indexOfObject:candidateString.string] withSpace:YES sender:self.client];
    }
}

- (void)activateServer:(id)sender {
    [sender overrideKeyboardWithKeyboardNamed:@"com.apple.keylayout.US"];
    if (sharedCandidates.delegate != self) {
        [sharedCandidates hide];
    }
    sharedCandidates.delegate = self;
}

- (void)deactivateServer:(id)sender {
    _rightCommandPressedAlone = NO;
    [self commitComposition:sender];
    if (sharedCandidates.delegate == self) {
        sharedCandidates.delegate = nil;
    }
}

- (void)dealloc {
    [rimeEngine destroySession:(RimeSessionId)_rimeSession];
}

- (NSMenu *)menu {
    return [(InputApplicationDelegate *)NSApp.delegate menu];
}

- (void)showIMEPreferences:(id)sender {
    [PreferencesWindowController showPreferences];
}

- (void)clickAbout:(NSMenuItem *)sender {
    [self openUrl:@"https://github.com/dongyuwei/hallelujahIM"];
}

- (void)clickUpgrade:(NSMenuItem *)sender {
    [self openUrl:@"https://github.com/dongyuwei/hallelujahIM/releases/latest"];
}

- (void)openUrl:(NSString *)url {
    NSWorkspace *ws = [NSWorkspace sharedWorkspace];

    NSWorkspaceOpenConfiguration *configuration = [NSWorkspaceOpenConfiguration new];
    configuration.promptsUserIfNeeded = YES;
    configuration.createsNewApplicationInstance = NO;

    [ws openURL:[NSURL URLWithString:url]
            configuration:configuration
        completionHandler:^(NSRunningApplication *_Nullable app, NSError *_Nullable error) {
            if (error) {
                NSLog(@"Failed to run the app: %@", error.localizedDescription);
            }
        }];
}

@end
