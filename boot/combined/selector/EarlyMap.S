/* SPDX-License-Identifier: BSD-2-Clause-Patent */
/*
 * Early identity map and cache control for the framebuffer menu.
 *
 * The selector is entered at EL1 with the MMU off.  With SCTLR_EL1.M == 0
 * the architecture treats every data access as Device-nGnRnE, so a
 * 1440x3200 white fill is millions of non-combinable stores and the menu
 * crawls.  Install a 4 GB identity map made of four 1 GB blocks, enable the
 * MMU and caches, and let the renderer work out of the D-cache:
 *
 *   0x00000000-0x3FFFFFFF  Device-nGnRnE   (peripherals, SPMI)
 *   0x40000000-0x7FFFFFFF  Device-nGnRnE
 *   0x80000000-0xBFFFFFFF  Normal WB       (kernel image, DTB, framebuffer)
 *   0xC0000000-0xFFFFFFFF  Device-nGnRnE
 *
 * Dirty framebuffer rectangles are cleaned by VA in EarlySplash.c so the
 * display controller, which does not snoop the CPU cache, sees every frame.
 * PianoBootSelectUnmap() is called from Entry.S right before the final jump:
 * it cleans the framebuffer and the BootShim record, drops the selector's
 * own lines, and turns the MMU/caches off again for the stock kernel or
 * BootShim (both expect the MMU off).
 */

.section .text.map,"ax",%progbits
.p2align 2

/* int PianoEarlyMapOn(void)
 * Returns 1 when the identity map was installed, 0 when the selector must
 * not touch the MMU (not EL1, or somebody already owns it). */
.global PianoEarlyMapOn
.type PianoEarlyMapOn,%function
PianoEarlyMapOn:
	mrs	x9, CurrentEL
	cmp	x9, #4
	b.ne	.Lmap_no
	mrs	x9, sctlr_el1
	tbnz	x9, #0, .Lmap_no		/* MMU already on: leave it alone */

	/* Line size from CTR_EL0.DminLine. */
	mrs	x13, ctr_el0
	ubfx	x13, x13, #16, #4
	mov	x14, #4
	lsl	x14, x14, x13			/* bytes per cache line */
	sub	x15, x14, #1

	/* The selector image and its stack are known-good in memory (we are
	 * executing from the image and the stack was written with caches
	 * off).  Discard every stale line so enabling the D-cache cannot
	 * resurrect old data. */
	adr	x10, _start
	adr	x11, __image_end
	bic	x10, x10, x15
	bic	x11, x11, x15			/* __image_end is 64-byte aligned */
1:
	cmp	x10, x11
	b.hs	2f
	dc	ivac, x10
	add	x10, x10, x14
	b	1b
2:
	dsb	sy
	ic	iallu
	dsb	sy
	isb

	/* Drop TLB entries left by ABL. */
	tlbi	vmalle1
	dsb	sy
	isb

	/* Attr0 = Normal WB WA non-transient, Attr1 = Device-nGnRnE. */
	mov	x9, #0xff
	msr	mair_el1, x9
	/* T0SZ=32 (4 GB VA), TG0=4 KB, inner-shareable WB walks,
	 * T1SZ=32/TG1=4 KB with EPD1=1 (TTBR1 unused), IPS=32-bit. */
	ldr	x9, =0x80a03520
	msr	tcr_el1, x9
	adr	x9, PianoEarlyMapTable
	msr	ttbr0_el1, x9
	isb

	/* Enable the MMU, D-cache and I-cache; clear WXN so the identity
	 * mapped Normal block remains executable. */
	mrs	x9, sctlr_el1
	mov	x10, #0x1005			/* M | C | I */
	orr	x9, x9, x10
	mov	x10, #0x80000			/* WXN */
	bic	x9, x9, x10
	msr	sctlr_el1, x9
	isb
	ic	iallu
	dsb	sy
	isb

	mov	w0, #1
	ret
.Lmap_no:
	mov	w0, #0
	ret
.size PianoEarlyMapOn, .-PianoEarlyMapOn

/* void PianoBootSelectUnmap(void)
 * Quiesce the caches and turn the MMU off.  Called from Entry.S with no
 * further stack use; only x9-x15 and x30 are touched, so the saved stock
 * kernel arguments and the entry target stay intact. */
.global PianoBootSelectUnmap
.type PianoBootSelectUnmap,%function
PianoBootSelectUnmap:
	mrs	x9, sctlr_el1
	tbz	x9, #0, .Lunmap_done
	/* Only tear down the map this selector installed. */
	adr	x10, PianoEarlyMapTable
	mrs	x11, ttbr0_el1
	cmp	x10, x11
	b.ne	.Lunmap_done

	mrs	x13, ctr_el0
	ubfx	x13, x13, #16, #4
	mov	x14, #4
	lsl	x14, x14, x13
	sub	x15, x14, #1

	/* Clean+invalidate the framebuffer: the last frame must be in memory
	 * for the display, and no stale line may survive into the kernel. */
	movz	x9, #0xb800, lsl #16
	movz	x10, #0x02b0, lsl #16
	add	x10, x10, x9
	bic	x9, x9, x15
1:
	cmp	x9, x10
	b.hs	2f
	dc	civac, x9
	add	x9, x9, x14
	b	1b
2:
	/* Clean+invalidate the BootShim request record. */
	movz	x9, #0xa7ff, lsl #16
	movk	x9, #0xf000
	add	x10, x9, #0x1000
3:
	cmp	x9, x10
	b.hs	4f
	dc	civac, x9
	add	x9, x9, x14
	b	3b
4:
	/* Discard the selector's own lines; its stack is dead at this point. */
	adr	x9, _start
	adr	x10, __image_end
	bic	x9, x9, x15
	bic	x10, x10, x15			/* __image_end is 64-byte aligned */
5:
	cmp	x9, x10
	b.hs	6f
	dc	ivac, x9
	add	x9, x9, x14
	b	5b
6:
	dsb	sy
	ic	iallu
	dsb	sy
	isb

	/* MMU off, caches off: the stock kernel/BootShim boot protocol. */
	mrs	x9, sctlr_el1
	mov	x10, #0x1005			/* M | C | I */
	bic	x9, x9, x10
	msr	sctlr_el1, x9
	isb
	ic	iallu
	dsb	sy
	isb
.Lunmap_done:
	ret
.size PianoBootSelectUnmap, .-PianoBootSelectUnmap

/* void PianoEarlyDiscardCache(void *Start, unsigned long Bytes)
 * Invalidate complete cache lines covering [Start, Start+Bytes).  Used to
 * drop stale DTB lines that ABL may have left before the D-cache is turned
 * on.  Works with the MMU off (VA == PA). */
.global PianoEarlyDiscardCache
.type PianoEarlyDiscardCache,%function
PianoEarlyDiscardCache:
	cbz	x1, .Ldiscard_done
	mrs	x9, ctr_el0
	ubfx	x9, x9, #16, #4
	mov	x10, #4
	lsl	x10, x10, x9			/* line bytes */
	sub	x11, x10, #1
	bic	x0, x0, x11
	add	x1, x0, x1
	add	x1, x1, x11
	bic	x1, x1, x11
1:
	cmp	x0, x1
	b.hs	2f
	dc	ivac, x0
	add	x0, x0, x10
	b	1b
2:
	dsb	sy
.Ldiscard_done:
	ret
.size PianoEarlyDiscardCache, .-PianoEarlyDiscardCache

/* Four 1 GB block descriptors; the table base must be 4 KB aligned. */
.section .rodata.map,"a",%progbits
.balign 4096
.global PianoEarlyMapTable
.type PianoEarlyMapTable,%object
PianoEarlyMapTable:
	.quad	0x0000000000000425	/* 0x00000000: Device-nGnRnE */
	.quad	0x0000000040000425	/* 0x40000000: Device-nGnRnE */
	.quad	0x0000000080000721	/* 0x80000000: Normal WB, inner shareable */
	.quad	0x00000000c0000425	/* 0xc0000000: Device-nGnRnE */
	.space	4064
.size PianoEarlyMapTable, .-PianoEarlyMapTable

.section .note.GNU-stack,"",%progbits
