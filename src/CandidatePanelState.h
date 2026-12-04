#import <Foundation/Foundation.h>

// Grid columns are clamped to this range. One column is the default list
// layout, while wider layouts remain available for users who prefer a grid.
enum {
    kCandidateGridMinColumns = 1,
    kCandidateGridMaxColumns = 9,
    kCandidateGridDefaultColumns = 1,
};

// Pure navigation state for the grid candidate panel: no AppKit, fully
// testable.
//
// Candidates are laid out `gridColumns` per row. One column is a vertical
// list and stays expanded while it is visible.
// - Left/Right cycle `gridActiveColumn` within the active row (wraps).
// - In a multi-column grid, Down expands on the first press and subsequent
//   presses move the active row down. Up collapses from row 0.
// - In the one-column list, Up and Down move through candidates directly.
//
// Every update resets to row 0 / column 0 (the input method clears the
// highlight whenever candidates refresh), navigation happens between updates.
@interface CandidatePanelState : NSObject

@property(nonatomic, readonly) NSArray<NSString *> *candidates;
@property(nonatomic, readonly) NSInteger gridColumns;     // grid: cells per row, 1-9
@property(nonatomic, readonly) NSInteger gridVisibleRows; // rows in window

- (instancetype)initWithCandidates:(NSArray<NSString *> *)candidates;

// Designated initializer. `columns` is clamped to
// kCandidateGridMinColumns...kCandidateGridMaxColumns.
- (instancetype)initWithCandidates:(NSArray<NSString *> *)candidates columns:(NSInteger)columns;

// Grid navigation.
- (void)gridMoveDown;  // moves down, expanding multi-column grids first
- (void)gridMoveUp;    // moves up, collapsing multi-column grids at row 0
- (void)gridMoveRight; // cycles within the active row
- (void)gridMoveLeft;

// 1-based selection key. In a list it selects a visible row. In a grid it
// selects a column within the active row.
- (NSInteger)indexForDigit:(NSInteger)digit;

@property(nonatomic, readonly) NSInteger selectedIndex; // absolute index of the highlight, 0 when empty
@property(nonatomic, readonly) BOOL gridIsExpanded;
@property(nonatomic, readonly) NSInteger gridActiveRow;
@property(nonatomic, readonly) NSInteger gridActiveColumn;
@property(nonatomic, readonly) NSInteger gridVisibleRowOffset;
@property(nonatomic, readonly) NSInteger gridTotalRows;
@property(nonatomic, readonly) NSInteger gridRenderedRowCount; // visible rows

@end
