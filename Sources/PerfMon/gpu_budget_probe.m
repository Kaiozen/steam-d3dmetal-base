#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <stdio.h>

int main(void)
{
    @autoreleasepool {
        id<MTLDevice> dev = MTLCreateSystemDefaultDevice();

        if (!dev) {
            fprintf(stderr, "MTLCreateSystemDefaultDevice failed\n");
            return 1;
        }

        printf("%llu\n",
               (unsigned long long)
               dev.recommendedMaxWorkingSetSize);
    }

    return 0;
}
