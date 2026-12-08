// Tests for TrackReorderMove(), used when dragging rows within the set list.
//
// SOURCES:

#import "TestSupport.h"
#import "TrackReorder.h"


static NSArray *sMakeArray(NSInteger count)
{
    NSMutableArray *result = [NSMutableArray array];
    for (NSInteger i = 0; i < count; i++) [result addObject:@(i)];
    return result;
}


// Reference: pull the dragged objects out, then insert them as a block
// where `row` ends up once the dragged objects above it are gone.
static NSArray *sExpectedReorder(NSArray *array, NSIndexSet *indexSet, NSInteger row)
{
    NSMutableArray *result = [array mutableCopy];
    NSArray *dragged = [array objectsAtIndexes:indexSet];

    [result removeObjectsAtIndexes:indexSet];

    NSInteger insertIndex = row - [indexSet countOfIndexesInRange:NSMakeRange(0, row)];
    [result insertObjects:dragged atIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(insertIndex, [dragged count])]];

    return result;
}


TEST_CASE(testNonContiguousSelectionAcrossDropRow)
{
    // Regression: dragging rows {1, 5} above row 3 used to drop track 5
    // and duplicate track 4.
    NSMutableArray *array = [sMakeArray(7) mutableCopy];
    NSMutableIndexSet *indexSet = [NSMutableIndexSet indexSet];
    [indexSet addIndex:1];
    [indexSet addIndex:5];

    TrackReorderMove(array, indexSet, 3, nil);

    NSArray *expected = @[ @0, @2, @1, @5, @3, @4, @6 ];
    TEST_CHECK([array isEqual:expected], @"got %@", [array componentsJoinedByString:@","]);
}


TEST_CASE(testAllSelectionsAndRows)
{
    NSInteger count = 7;
    NSArray *original = sMakeArray(count);

    for (NSUInteger mask = 1; mask < (1u << count); mask++) {
        NSMutableIndexSet *indexSet = [NSMutableIndexSet indexSet];
        for (NSInteger i = 0; i < count; i++) {
            if (mask & (1u << i)) [indexSet addIndex:i];
        }

        for (NSInteger row = 0; row <= count; row++) {
            NSMutableArray *array  = [original mutableCopy];
            NSMutableArray *mirror = [original mutableCopy];

            // The mirror replays the reported moves, as NSTableView does
            TrackReorderMove(array, indexSet, row, ^(NSUInteger fromIndex, NSUInteger toIndex) {
                id object = [mirror objectAtIndex:fromIndex];
                [mirror removeObjectAtIndex:fromIndex];
                [mirror insertObject:object atIndex:toIndex];
            });

            NSArray *expected = sExpectedReorder(original, indexSet, row);

            TEST_CHECK([array isEqual:expected], @"rows %@ -> %ld: got %@, expected %@",
                indexSet, (long)row,
                [array componentsJoinedByString:@","], [expected componentsJoinedByString:@","]);

            TEST_CHECK([mirror isEqual:array], @"rows %@ -> %ld: moves don't match array", indexSet, (long)row);
        }
    }
}


TEST_CASE(testOutOfRangeIndexesAreIgnored)
{
    NSMutableArray *array = [sMakeArray(3) mutableCopy];
    TrackReorderMove(array, [NSIndexSet indexSetWithIndex:10], 0, nil);
    TEST_CHECK([array isEqual:sMakeArray(3)]);
}


int main(int argc, const char *argv[])
{
    TEST_RUN(testNonContiguousSelectionAcrossDropRow);
    TEST_RUN(testAllSelectionsAndRows);
    TEST_RUN(testOutOfRangeIndexesAreIgnored);
    TEST_FINISH();
}
