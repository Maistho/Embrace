// Tests for HugRingBuffer.
//
// SOURCES: Source/HugRingBuffer.m

#import "TestSupport.h"
#import "HugRingBuffer.h"

#include <mach/mach.h>
#include <mach/mach_vm.h>


static NSInteger sCountVMRegions(void)
{
    NSInteger count = 0;
    mach_vm_address_t address = 0;

    while (1) {
        mach_vm_size_t size = 0;
        vm_region_basic_info_data_64_t info;
        mach_msg_type_number_t infoCount = VM_REGION_BASIC_INFO_COUNT_64;
        mach_port_t objectName = MACH_PORT_NULL;

        kern_return_t kr = mach_vm_region(
            mach_task_self(), &address, &size, VM_REGION_BASIC_INFO_64,
            (vm_region_info_t)&info, &infoCount, &objectName
        );

        if (kr != KERN_SUCCESS) break;

        count++;
        address += size;
    }

    return count;
}


TEST_CASE(testCreateDoesNotLeakMappings)
{
    // Warm up anything that allocates on first use
    HugRingBufferFree(HugRingBufferCreate(8196));

    NSInteger before = sCountVMRegions();

    HugRingBuffer *buffer = HugRingBufferCreate(8196);
    TEST_CHECK(buffer != NULL);

    NSInteger during = sCountVMRegions();

    HugRingBufferFree(buffer);

    NSInteger after = sCountVMRegions();

    // A buffer is two mappings of the same pages. Allow a little slack
    // for unrelated allocations, but not one mapping per retry.
    TEST_CHECK((during - before) <= 4, @"creating one buffer added %ld VM regions", (long)(during - before));
    TEST_CHECK((after - before) <= 2, @"%ld VM regions remained after free", (long)(after - before));
}


TEST_CASE(testCapacityIsRoundedToPageSize)
{
    HugRingBuffer *buffer = HugRingBufferCreate(8196);
    TEST_CHECK(HugRingBufferGetCapacity(buffer) == (CFIndex)round_page(8196));
    HugRingBufferFree(buffer);
}


TEST_CASE(testWriteAndReadAcrossWrap)
{
    HugRingBuffer *buffer = HugRingBufferCreate(1);
    CFIndex capacity = HugRingBufferGetCapacity(buffer);

    UInt8 chunk[1000];
    UInt8 readBack[1000];
    UInt8 value = 0;

    // Push enough data through to wrap several times
    for (NSInteger round = 0; round < ((capacity / sizeof(chunk)) * 5); round++) {
        for (NSInteger i = 0; i < sizeof(chunk); i++) chunk[i] = value++;

        TEST_CHECK(HugRingBufferWrite(buffer, chunk, sizeof(chunk)));
        TEST_CHECK(HugRingBufferRead(buffer, readBack, sizeof(readBack)));
        TEST_CHECK(memcmp(chunk, readBack, sizeof(chunk)) == 0, @"round %ld", (long)round);
    }

    HugRingBufferFree(buffer);
}


TEST_CASE(testFullAndEmpty)
{
    HugRingBuffer *buffer = HugRingBufferCreate(1);
    CFIndex capacity = HugRingBufferGetCapacity(buffer);

    UInt8 byte = 0;
    TEST_CHECK(!HugRingBufferRead(buffer, &byte, 1), @"read from empty buffer");

    NSMutableData *data = [NSMutableData dataWithLength:capacity];
    TEST_CHECK(HugRingBufferWrite(buffer, [data mutableBytes], capacity));
    TEST_CHECK(!HugRingBufferWrite(buffer, &byte, 1), @"write to full buffer");

    TEST_CHECK(HugRingBufferGetReadableLength(buffer) == capacity);

    HugRingBufferConfirmReadAll(buffer);
    TEST_CHECK(HugRingBufferGetReadPtr(buffer, 1) == NULL);
    TEST_CHECK(HugRingBufferGetReadableLength(buffer) == 0);

    TEST_CHECK(HugRingBufferWrite(buffer, &byte, 1));
    TEST_CHECK(HugRingBufferGetReadableLength(buffer) == 1);

    HugRingBufferFree(buffer);
}


int main(int argc, const char *argv[])
{
    TEST_RUN(testCreateDoesNotLeakMappings);
    TEST_RUN(testCapacityIsRoundedToPageSize);
    TEST_RUN(testWriteAndReadAcrossWrap);
    TEST_RUN(testFullAndEmpty);
    TEST_FINISH();
}
