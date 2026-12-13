#!/bin/sh
# tests/host/ticks.sh
#
# Copyright (c) December 2026 Phillip Stevens (feilipu)
#
# Permission is hereby granted, free of charge, to any person obtaining a copy
# of this software and associated documentation files (the "Software"), to deal
# in the Software without restriction, including without limitation the rights
# to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
# copies of the Software, and to permit persons to whom the Software is
# furnished to do so, subject to the following conditions:
#
# The above copyright notice and this permission notice shall be included in all
# copies or substantial portions of the Software.
#
# THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
# IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
# FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
# AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
# LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
# OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
# SOFTWARE.
#
# Print the z88dk-ticks binary the host proofs should run.
# TICKS wins when it is set. A source-cut DMA binary is next.
# Otherwise the name on PATH is printed. The DMA probe fails with
# "wrong ticks" when that binary cannot move a Z180 DMA0 block.
if [ -n "${TICKS:-}" ]; then
    printf '%s\n' "$TICKS"
elif [ -n "${Z88DK:-}" ] && [ -x "$Z88DK/src/ticks/z88dk-ticks" ]; then
    printf '%s\n' "$Z88DK/src/ticks/z88dk-ticks"
elif [ -x /home/phillip/src/z88dk/src/ticks/z88dk-ticks ]; then
    printf '%s\n' /home/phillip/src/z88dk/src/ticks/z88dk-ticks
elif [ -x /data/z88dk/src/ticks/z88dk-ticks ]; then
    printf '%s\n' /data/z88dk/src/ticks/z88dk-ticks
else
    printf '%s\n' z88dk-ticks
fi
