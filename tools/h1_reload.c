/* Linux diagnostic: keep the host alive but unload the whole private H1
 * image (including app_render) between jobs. No symbols escape the handle. */
#include <dlfcn.h>
#include <stdio.h>

int main(int argc, char **argv)
{
    if (argc < 7 || (argc - 2) % 5)
        return 2;
    for (int i = 2; i < argc; i += 5) {
        void *image = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
        if (!image) {
            fprintf(stderr, "%s\n", dlerror());
            return 3;
        }
        int (*run)(int, char **) = dlsym(image, "reference_main");
        if (!run || run(6, argv+i-1) || dlclose(image))
            return 4;
    }
    return 0;
}
