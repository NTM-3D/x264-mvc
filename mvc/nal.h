/* Annex B MVC NAL adaptation, GPL-2.0-or-later.
 * Original implementation using the published H.264 Annex H syntax. */
#ifndef X264_MVC_NAL_H
#define X264_MVC_NAL_H
#include <stdint.h>
#include <stdio.h>
#include "x264.h"
int x264_mvc_write_au( FILE *out, FILE *depout, const x264_nal_t *base, int base_count,
                       const x264_nal_t *dep, int dep_count, int level_idc, unsigned mask );
#endif
