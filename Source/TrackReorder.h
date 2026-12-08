// (c) 2014-2024 Ricci Adams
// MIT License (or) 1-clause BSD License

#import <Foundation/Foundation.h>

typedef void (^TrackReorderMoveBlock)(NSUInteger fromIndex, NSUInteger toIndex);

// Moves the objects at indexSet so that they end up, in their original order,
// directly above the object that was at `row` before the move.
//
// moveBlock (optional) is called for each single-object move, before the array
// is modified, so a table view can mirror it with -moveRowAtIndex:toIndex:.
//
static inline void TrackReorderMove(NSMutableArray *array, NSIndexSet *indexSet, NSInteger row, TrackReorderMoveBlock moveBlock)
{
    __block NSInteger oldIndexOffset = 0;
    __block NSInteger newIndexOffset = 0;

    [indexSet enumerateIndexesUsingBlock:^(NSUInteger oldIndex, BOOL *stop) {
        NSInteger fromIndex, toIndex;

        if ((NSInteger)oldIndex < row) {
            // Earlier moves of rows above `row` shifted this row up
            fromIndex = oldIndex + oldIndexOffset;
            toIndex   = row - 1;
            oldIndexOffset--;
        } else {
            // Moves of rows above `row` don't affect rows at or below it
            fromIndex = oldIndex;
            toIndex   = row + newIndexOffset;
            newIndexOffset++;
        }

        if ((fromIndex < 0) || (fromIndex >= (NSInteger)[array count])) return;
        if ((toIndex   < 0) || (toIndex   >= (NSInteger)[array count])) return;

        id object = [array objectAtIndex:fromIndex];

        if (moveBlock) moveBlock(fromIndex, toIndex);

        [array removeObjectAtIndex:fromIndex];
        [array insertObject:object atIndex:toIndex];
    }];
}
