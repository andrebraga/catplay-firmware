/* -----------------------------------------------------------------------------
Software License for The Fraunhofer FDK AAC Codec Library for Android

© Copyright  1995 - 2018 Fraunhofer-Gesellschaft zur Förderung der angewandten
Forschung e.V. All rights reserved.

 1.    INTRODUCTION
The Fraunhofer FDK AAC Codec Library for Android ("FDK AAC Codec") is software
that implements the MPEG Advanced Audio Coding ("AAC") encoding and decoding
scheme for digital audio. This FDK AAC Codec software is intended to be used on
a wide variety of Android devices.

AAC's HE-AAC and HE-AAC v2 versions are regarded as today's most efficient
general perceptual audio codecs. AAC-ELD is considered the best-performing
full-bandwidth communications codec by independent studies and is widely
deployed. AAC has been standardized by ISO and IEC as part of the MPEG
specifications.

Patent licenses for necessary patent claims for the FDK AAC Codec (including
those of Fraunhofer) may be obtained through Via Licensing
(www.vialicensing.com) or through the respective patent owners individually for
the purpose of encoding or decoding bit streams in products that are compliant
with the ISO/IEC MPEG audio standards. Please note that most manufacturers of
Android devices already license these patent claims through Via Licensing or
directly from the patent owners, and therefore FDK AAC Codec software may
already be covered under those patent licenses when it is used for those
licensed purposes only.

Commercially-licensed AAC software libraries, including floating-point versions
with enhanced sound quality, are also available from Fraunhofer. Users are
encouraged to check the Fraunhofer website for additional applications
information and documentation.

2.    COPYRIGHT LICENSE

Redistribution and use in source and binary forms, with or without modification,
are permitted without payment of copyright license fees provided that you
satisfy the following conditions:

You must retain the complete text of this software license in redistributions of
the FDK AAC Codec or your modifications thereto in source code form.

You must retain the complete text of this software license in the documentation
and/or other materials provided with redistributions of the FDK AAC Codec or
your modifications thereto in binary form. You must make available free of
charge copies of the complete source code of the FDK AAC Codec and your
modifications thereto to recipients of copies in binary form.

The name of Fraunhofer may not be used to endorse or promote products derived
from this library without prior written permission.

You may not charge copyright license fees for anyone to use, copy or distribute
the FDK AAC Codec software or your modifications thereto.

Your modified versions of the FDK AAC Codec must carry prominent notices stating
that you changed the software and the date of any change. For modified versions
of the FDK AAC Codec, the term "Fraunhofer FDK AAC Codec Library for Android"
must be replaced by the term "Third-Party Modified Version of the Fraunhofer FDK
AAC Codec Library for Android."

3.    NO PATENT LICENSE

NO EXPRESS OR IMPLIED LICENSES TO ANY PATENT CLAIMS, including without
limitation the patents of Fraunhofer, ARE GRANTED BY THIS SOFTWARE LICENSE.
Fraunhofer provides no warranty of patent non-infringement with respect to this
software.

You may use this FDK AAC Codec software or modifications thereto only for
purposes that are authorized by appropriate patent licenses.

4.    DISCLAIMER

This FDK AAC Codec software is provided by Fraunhofer on behalf of the copyright
holders and contributors "AS IS" and WITHOUT ANY EXPRESS OR IMPLIED WARRANTIES,
including but not limited to the implied warranties of merchantability and
fitness for a particular purpose. IN NO EVENT SHALL THE COPYRIGHT HOLDER OR
CONTRIBUTORS BE LIABLE for any direct, indirect, incidental, special, exemplary,
or consequential damages, including but not limited to procurement of substitute
goods or services; loss of use, data, or profits, or business interruption,
however caused and on any theory of liability, whether in contract, strict
liability, or tort (including negligence), arising in any way out of the use of
this software, even if advised of the possibility of such damage.

5.    CONTACT INFORMATION

Fraunhofer Institute for Integrated Circuits IIS
Attention: Audio and Multimedia Departments - FDK AAC LL
Am Wolfsmantel 33
91058 Erlangen, Germany

www.iis.fraunhofer.de/amm
amm-info@iis.fraunhofer.de
----------------------------------------------------------------------------- */

/******************* Library for basic calculation routines ********************

   Author(s):

   Description:

*******************************************************************************/

#if defined(__mips_dsp) && !defined(__mips16)

#ifndef FUNCTION_getScalefactor_DBL
#define FUNCTION_getScalefactor_DBL
/*!
 *
 *  \brief Calculate max possible scale factor for input vector
 *
 *  \return Maximum scale factor
 *
 *  This function can constitute a significant amount of computational
 * complexity - very much depending on the bitrate. Since it is a rather small
 * function, effective assembler optimization might be possible.
 *
 */
SCALE_INLINE
INT getScalefactor(const FIXP_DBL *vector, /*!< Pointer to input vector */
                   INT len)                /*!< Length of input vector */
{
  INT i;
  FIXP_DBL maxVal = FL2FX_DBL(0.0f);

  for (i = len; i != 0; i--) {
    maxVal |= __builtin_mips_absq_s_w(*vector++);
  }

  return fixMax((INT)0, (CntLeadingZeros(maxVal) - 1));
}
#endif

#endif /*__mips_dsp */

/* ---------- Ingenic XBurst MXU1 overrides (X1600) ---------- */
#if defined(__mips_mxu) && !defined(__mips16)

#include <jzmedia.h>

/* Non-saturating scaleValues: FIXP_DBL in-place */
#ifndef FUNCTION_scaleValues_DBL
#define FUNCTION_scaleValues_DBL
SCALE_INLINE
void scaleValues(FIXP_DBL *vector, INT len, INT scalefactor) {
  if (scalefactor == 0) return;
  INT i = 0;
  if (scalefactor > 0) {
    while (i + 2 <= len) {
      FIXP_DBL *p = &vector[i];
      S32LDD(xr1, p, 0);
      S32LDD(xr2, p, 4);
      D32SLLV(xr1, xr2, scalefactor);
      S32STD(xr1, p, 0);
      S32STD(xr2, p, 4);
      i += 2;
    }
    for (; i < len; i++) vector[i] <<= scalefactor;
  } else {
    INT rshift = -scalefactor;
    while (i + 2 <= len) {
      FIXP_DBL *p = &vector[i];
      S32LDD(xr1, p, 0);
      S32LDD(xr2, p, 4);
      D32SARV(xr1, xr2, rshift);
      S32STD(xr1, p, 0);
      S32STD(xr2, p, 4);
      i += 2;
    }
    for (; i < len; i++) vector[i] >>= rshift;
  }
}
#endif

/* Non-saturating scaleValues: FIXP_DBL src -> FIXP_DBL dst */
#ifndef FUNCTION_scaleValues_DBLDBL
#define FUNCTION_scaleValues_DBLDBL
SCALE_INLINE
void scaleValues(FIXP_DBL *dst, const FIXP_DBL *src, INT len, INT scalefactor) {
  if (scalefactor == 0) {
    FDKmemmove(dst, src, len * sizeof(FIXP_DBL));
    return;
  }
  INT i = 0;
  if (scalefactor > 0) {
    while (i + 2 <= len) {
      S32LDD(xr1, src, 0);
      S32LDD(xr2, src, 4);
      D32SLLV(xr1, xr2, scalefactor);
      S32STD(xr1, dst, 0);
      S32STD(xr2, dst, 4);
      src += 2; dst += 2; i += 2;
    }
    for (; i < len; i++) *dst++ = *src++ << scalefactor;
  } else {
    INT rshift = -scalefactor;
    while (i + 2 <= len) {
      S32LDD(xr1, src, 0);
      S32LDD(xr2, src, 4);
      D32SARV(xr1, xr2, rshift);
      S32STD(xr1, dst, 0);
      S32STD(xr2, dst, 4);
      src += 2; dst += 2; i += 2;
    }
    for (; i < len; i++) *dst++ = *src++ >> rshift;
  }
}
#endif

/* Saturating scaleValuesSaturate: FIXP_DBL in-place.
 * Right-shift path is 2-way SIMD (no overflow possible, just clamp to MIN+1).
 * Left-shift falls back to scalar (saturated left shift needs per-element
 * overflow check that doesn't map cleanly to MXU1 ops). */
#ifndef FUNCTION_scaleValuesSaturate_DBL
#define FUNCTION_scaleValuesSaturate_DBL
SCALE_INLINE
void scaleValuesSaturate(FIXP_DBL *vector, INT len, INT scalefactor) {
  if (scalefactor == 0) return;
  scalefactor = fixmax_I(fixmin_I(scalefactor, (INT)DFRACT_BITS - 1),
                         (INT) - (DFRACT_BITS - 1));
  INT i = 0;
  if (scalefactor < 0) {
    INT rshift = -scalefactor;
    const FIXP_DBL minp1 = (FIXP_DBL)MINVAL_DBL + (FIXP_DBL)1;
    S32I2M(xr3, minp1);
    while (i + 2 <= len) {
      FIXP_DBL *p = &vector[i];
      S32LDD(xr1, p, 0);
      S32LDD(xr2, p, 4);
      D32SARV(xr1, xr2, rshift);
      S32MAX(xr1, xr1, xr3);
      S32MAX(xr2, xr2, xr3);
      S32STD(xr1, p, 0);
      S32STD(xr2, p, 4);
      i += 2;
    }
    for (; i < len; i++) {
      FIXP_DBL v = vector[i] >> rshift;
      vector[i] = (v > minp1) ? v : minp1;
    }
  } else {
    for (; i < len; i++) {
      vector[i] = scaleValueSaturate(vector[i], scalefactor);
    }
  }
}
#endif

/* Saturating scaleValuesSaturate: FIXP_DBL src -> FIXP_DBL dst. Same strategy. */
#ifndef FUNCTION_scaleValuesSaturate_DBL_DBL
#define FUNCTION_scaleValuesSaturate_DBL_DBL
SCALE_INLINE
void scaleValuesSaturate(FIXP_DBL *dst, FIXP_DBL *src, INT len,
                         INT scalefactor) {
  if (scalefactor == 0) {
    FDKmemmove(dst, src, len * sizeof(FIXP_DBL));
    return;
  }
  scalefactor = fixmax_I(fixmin_I(scalefactor, (INT)DFRACT_BITS - 1),
                         (INT) - (DFRACT_BITS - 1));
  INT i = 0;
  if (scalefactor < 0) {
    INT rshift = -scalefactor;
    const FIXP_DBL minp1 = (FIXP_DBL)MINVAL_DBL + (FIXP_DBL)1;
    S32I2M(xr3, minp1);
    while (i + 2 <= len) {
      S32LDD(xr1, src, 0);
      S32LDD(xr2, src, 4);
      D32SARV(xr1, xr2, rshift);
      S32MAX(xr1, xr1, xr3);
      S32MAX(xr2, xr2, xr3);
      S32STD(xr1, dst, 0);
      S32STD(xr2, dst, 4);
      src += 2; dst += 2; i += 2;
    }
    for (; i < len; i++) {
      FIXP_DBL v = *src++ >> rshift;
      *dst++ = (v > minp1) ? v : minp1;
    }
  } else {
    for (; i < len; i++) {
      *dst++ = scaleValueSaturate(*src++, scalefactor);
    }
  }
}
#endif

/* ---- 16-bit (FIXP_SGL) variants: 4-way SIMD via Q16 ops ---- */

/* Non-saturating scaleValues: FIXP_SGL in-place. 4 halfwords per iter. */
#ifndef FUNCTION_scaleValues_SGL
#define FUNCTION_scaleValues_SGL
SCALE_INLINE
void scaleValues(FIXP_SGL *vector, INT len, INT scalefactor) {
  if (scalefactor == 0) return;
  INT i = 0;
  if (scalefactor > 0) {
    scalefactor = fixmin_I(scalefactor, (INT)(FRACT_BITS - 1));
    while (i + 4 <= len) {
      FIXP_SGL *p = &vector[i];
      S32LDD(xr1, p, 0);    /* 2 int16s */
      S32LDD(xr2, p, 4);    /* 2 int16s */
      Q16SLLV(xr1, xr2, scalefactor);  /* dual-pair quad-16 left shift */
      S32STD(xr1, p, 0);
      S32STD(xr2, p, 4);
      i += 4;
    }
    for (; i < len; i++) vector[i] <<= scalefactor;
  } else {
    INT rshift = fixmin_I(-scalefactor, (INT)FRACT_BITS - 1);
    while (i + 4 <= len) {
      FIXP_SGL *p = &vector[i];
      S32LDD(xr1, p, 0);
      S32LDD(xr2, p, 4);
      Q16SARV(xr1, xr2, rshift);
      S32STD(xr1, p, 0);
      S32STD(xr2, p, 4);
      i += 4;
    }
    for (; i < len; i++) vector[i] >>= rshift;
  }
}
#endif

/* Non-saturating scaleValues: FIXP_SGL src -> FIXP_SGL dst. */
#ifndef FUNCTION_scaleValues_SGLSGL
#define FUNCTION_scaleValues_SGLSGL
SCALE_INLINE
void scaleValues(FIXP_SGL *dst, const FIXP_SGL *src, INT len, INT scalefactor) {
  if (scalefactor == 0) {
    if (dst != src) FDKmemmove(dst, src, len * sizeof(FIXP_SGL));
    return;
  }
  INT i = 0;
  if (scalefactor > 0) {
    scalefactor = fixmin_I(scalefactor, (INT)(FRACT_BITS - 1));
    while (i + 4 <= len) {
      S32LDD(xr1, src, 0);
      S32LDD(xr2, src, 4);
      Q16SLLV(xr1, xr2, scalefactor);
      S32STD(xr1, dst, 0);
      S32STD(xr2, dst, 4);
      src += 4; dst += 4; i += 4;
    }
    for (; i < len; i++) *dst++ = *src++ << scalefactor;
  } else {
    INT rshift = fixmin_I(-scalefactor, (INT)FRACT_BITS - 1);
    while (i + 4 <= len) {
      S32LDD(xr1, src, 0);
      S32LDD(xr2, src, 4);
      Q16SARV(xr1, xr2, rshift);
      S32STD(xr1, dst, 0);
      S32STD(xr2, dst, 4);
      src += 4; dst += 4; i += 4;
    }
    for (; i < len; i++) *dst++ = *src++ >> rshift;
  }
}
#endif

/* Saturating scaleValuesSaturate: FIXP_SGL in-place.
 * Right shift is vectorized (no overflow, clamp to MIN+1 via D16MAX).
 * Left shift falls back to scalar for the same reason as the DBL case. */
#ifndef FUNCTION_scaleValuesSaturate_SGL
#define FUNCTION_scaleValuesSaturate_SGL
SCALE_INLINE
void scaleValuesSaturate(FIXP_SGL *vector, INT len, INT scalefactor) {
  if (scalefactor == 0) return;
  scalefactor = fixmax_I(fixmin_I(scalefactor, (INT)DFRACT_BITS - 1),
                         (INT) - (DFRACT_BITS - 1));
  INT i = 0;
  if (scalefactor < 0) {
    INT rshift = -scalefactor;
    /* Pack two FIXP_SGL MIN+1 values (int16 = -32767 = 0x8001) into one 32-bit XR reg */
    const INT minp1_pair = (INT)0x80018001;
    S32I2M(xr3, minp1_pair);
    while (i + 4 <= len) {
      FIXP_SGL *p = &vector[i];
      S32LDD(xr1, p, 0);
      S32LDD(xr2, p, 4);
      Q16SARV(xr1, xr2, rshift);
      D16MAX(xr1, xr1, xr3);
      D16MAX(xr2, xr2, xr3);
      S32STD(xr1, p, 0);
      S32STD(xr2, p, 4);
      i += 4;
    }
    for (; i < len; i++) {
      vector[i] = FX_DBL2FX_SGL(
          scaleValueSaturate(FX_SGL2FX_DBL(vector[i]), scalefactor));
    }
  } else {
    for (; i < len; i++) {
      vector[i] = FX_DBL2FX_SGL(
          scaleValueSaturate(FX_SGL2FX_DBL(vector[i]), scalefactor));
    }
  }
}
#endif

/* Saturating scaleValuesSaturate: FIXP_SGL src -> FIXP_SGL dst. Same strategy. */
#ifndef FUNCTION_scaleValuesSaturate_SGL_SGL
#define FUNCTION_scaleValuesSaturate_SGL_SGL
SCALE_INLINE
void scaleValuesSaturate(FIXP_SGL *dst, FIXP_SGL *src, INT len,
                         INT scalefactor) {
  if (scalefactor == 0) {
    if (dst != src) FDKmemmove(dst, src, len * sizeof(FIXP_SGL));
    return;
  }
  scalefactor = fixmax_I(fixmin_I(scalefactor, (INT)DFRACT_BITS - 1),
                         (INT) - (DFRACT_BITS - 1));
  INT i = 0;
  if (scalefactor < 0) {
    INT rshift = -scalefactor;
    const INT minp1_pair = (INT)0x80018001;
    S32I2M(xr3, minp1_pair);
    while (i + 4 <= len) {
      S32LDD(xr1, src, 0);
      S32LDD(xr2, src, 4);
      Q16SARV(xr1, xr2, rshift);
      D16MAX(xr1, xr1, xr3);
      D16MAX(xr2, xr2, xr3);
      S32STD(xr1, dst, 0);
      S32STD(xr2, dst, 4);
      src += 4; dst += 4; i += 4;
    }
    for (; i < len; i++) {
      *dst++ = FX_DBL2FX_SGL(
          scaleValueSaturate(FX_SGL2FX_DBL(*src++), scalefactor));
    }
  } else {
    for (; i < len; i++) {
      *dst++ = FX_DBL2FX_SGL(
          scaleValueSaturate(FX_SGL2FX_DBL(*src++), scalefactor));
    }
  }
}
#endif

#endif /* __mips_mxu */
