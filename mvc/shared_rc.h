/* Rate control shared by the two views of an MVC encode. GPL-2.0-or-later.
 *
 * Only the total is limited. Both views draw on one buffer; at every picture
 * each may use the part that matches its share of the coming need. Need is
 * bits * qscale^2: a view coded more coarsely than the other is given more
 * until both have the same quantizer, so the split follows the content.
 *
 * Pictures are coded strictly in turn (base n, dependent n, base n+1, ...),
 * which is why no locking is needed. */
#ifndef X264_MVC_SHARED_RC_H
#define X264_MVC_SHARED_RC_H

typedef struct x264_mvc_shared_rc_t
{
    int vbv;                    /* a shared peak and buffer are in force */
    double rate, size, refill;  /* bits per second, bits, bits per picture pair */
    double fill;                /* fullness before the current pair */
    double base_bits;           /* size of the base picture of the current pair */
    double base_share;          /* used until something has been measured */
    double cplx[2], satd[2];    /* recent need, and the SATD they came from */
    double pair_cplx, pair_satd;
    double ahead[2];            /* SATD of the pictures in the lookahead */
    int abr;                    /* one average bitrate for both views */
    double abr_cplx[2], abr_wanted[2], abr_bits[2], abr_rate[2];
} x264_mvc_shared_rc_t;

/* Part of the shared budget that view v (0 base, 1 dependent) may use now. */
static inline double x264_mvc_shared_weight( const x264_mvc_shared_rc_t *s, int v )
{
    double base = s->base_share;
    if( s->cplx[0] + s->cplx[1] > 0 )
    {
        double c0 = s->cplx[0], c1 = s->cplx[1];
        if( s->ahead[0] > 0 && s->ahead[1] > 0 && s->satd[0] > 0 && s->satd[1] > 0 )
        {
            c0 *= s->ahead[0] / s->satd[0];
            c1 *= s->ahead[1] / s->satd[1];
        }
        base = c0 / (c0 + c1);
    }
    base = base < .05 ? .05 : base > .95 ? .95 : base;
    return v ? 1 - base : base;
}

/* Bits view v may spend on its current picture without breaking the total. */
static inline double x264_mvc_shared_available( const x264_mvc_shared_rc_t *s, int v )
{
    double part = s->fill * x264_mvc_shared_weight( s, v );
    double left = v ? s->fill - s->base_bits : s->fill;
    part = (part < left ? part : left) - 512; /* MVC NAL headers */
    return part > 0 ? part : 0;
}

static inline void x264_mvc_shared_settle( x264_mvc_shared_rc_t *s, int v, double bits, double qscale, double satd )
{
    s->abr_bits[v] += bits;
    bits += 256;
    if( !v )
    {
        s->base_bits = bits;
        s->pair_cplx = bits * qscale * qscale;
        s->pair_satd = satd;
        return;
    }
    const double decay = .85; /* follows a change within a few pictures */
    s->cplx[0] = s->cplx[0] * decay + s->pair_cplx;
    s->satd[0] = s->satd[0] * decay + s->pair_satd;
    s->cplx[1] = s->cplx[1] * decay + bits * qscale * qscale;
    s->satd[1] = s->satd[1] * decay + satd;
    s->fill -= s->base_bits + bits;
    s->base_bits = 0;
    if( s->fill < 0 )
        s->fill = 0; /* reported by the buffer check of the CLI */
    s->fill += s->refill;
    if( s->fill > s->size )
        s->fill = s->size;
}
#endif
