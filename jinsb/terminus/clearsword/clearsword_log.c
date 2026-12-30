#include "common.h"

#include <stdarg.h>

extern void app_log(const char *line);

void clearsword_log(const char *format, ...) {
    char line[1024];
    va_list arguments;
    va_start(arguments, format);
    vsnprintf(line, sizeof line, format, arguments);
    va_end(arguments);
    app_log(line);
}
