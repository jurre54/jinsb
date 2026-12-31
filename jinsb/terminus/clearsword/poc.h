#ifndef poc_h
#define poc_h

#include "common.h"

kern_return_t pe_init(void);
kern_return_t pe_v1(void);
kern_return_t pe(void);

int clearsword_run(void);
uint64_t clearsword_current_proc(void);
uint64_t clearsword_current_task(void);
int clearsword_kernel_info(uint64_t *base, uint64_t *slide);
uint64_t clearsword_normalize_kernel_pointer(uint64_t pointer);

#endif /* poc_h */
