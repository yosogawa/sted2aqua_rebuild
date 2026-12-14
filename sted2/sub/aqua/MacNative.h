/*
 * MacNative.h — C API for the macOS AppKit / Cocoa display backend
 * (DISPLAY_MAC_NATIVE). Implementations live in aqua/*.m.
 *
 * Future SDL3 backend should mirror this surface as Sdl3_*.
 */

#ifndef _MAC_NATIVE_H_
#define _MAC_NATIVE_H_

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* --- lifecycle / window --- */
void MacNative_start_main(int (*mainPtr)(int, char **), int argc, char **argv);
void MacNative_setup_default_path(void);
void MacNative_init_window(void);
void MacNative_close_window(void);
void MacNative_present_main_window(void);
/* Composite dirty VRAM now (also called from key_wait). */
void MacNative_display_flush(void);

/* --- text graphics --- */
void MacNative_txbox(int16_t x0, int16_t y0, int16_t x1, int16_t y1, uint16_t p);
void MacNative_txxline(uint16_t p, int16_t x0, int16_t y0, int16_t x1, uint16_t ls);
void MacNative_txyline(uint16_t p, int16_t x0, int16_t y0, int16_t y1, uint16_t ls);
void MacNative_trev(int xch, int ych, int lch, int col);
void MacNative_rev_area(int r_ad, int r_ln, int edit_scr);
void MacNative_tfill(uint16_t p, int16_t x0, int16_t y0, int16_t x1, int16_t y1, uint16_t ls);
void MacNative_trascpy(int dst, int src, int line, int mode);
void MacNative_t_scrw(int x1, int y1, int xs, int ys, int x2, int y2);
void MacNative_tclr(void);
void MacNative_cls_al(void);
void MacNative_cls_eol(void);
void MacNative_cls_ed(void);
int  MacNative_tpalet(int pal, int col);
int  MacNative_tcolor(int col);
int  MacNative_SetTCol(int col);
void MacNative_curon(void);
void MacNative_curoff(void);
void MacNative_tlocate(int x, int y);
void MacNative_tputs(const char *message);
int  MacNative_defchr(int type, int code, const void *buff);

/* --- graphics --- */
void MacNative_gbox(int x1, int y1, int x2, int y2, unsigned int col, unsigned int ls);
void MacNative_gfill(int x1, int y1, int x2, int y2, int col);
int  MacNative_gpoint(int x, int y);
void MacNative_gline(int x1, int y1, int x2, int y2, int col, int ls);
void MacNative_tg_copy(int edit_scr);
void MacNative_tg_copy2(int edit_scr);
void MacNative_ghome(int home_flag);
void MacNative_gclr(void);
void MacNative_overlap(void);
int  MacNative_gpalet(int pal, int col);
int  MacNative_gcolor(int col);
int  MacNative_SetGCol(int col);
void MacNative_gputs(int x0, int y0, const char *message);

/* --- keyboard --- */
int  MacNative_key_init(void);
int  MacNative_keyin(int code);
int  MacNative_keyinp(void);
int  MacNative_sftsns(void);
int  MacNative_bitsns(int group);
int  MacNative_keysns(void);
int  MacNative_key_readable(void);
void MacNative_key_wait(void);
void MacNative_midi_wait(void);
void MacNative_ledmod(int code, int onoff);
void MacNative_post_command_key(unsigned int ch, int with_shift);
void MacNative_register_key(const char *str);
int  MacNative_appkit_request_busy(void);

/* Soft keyboard emulator (m_keyb): hold-state BITSNS only while inside. */
void MacNative_mkeyb_enter(void);
void MacNative_mkeyb_leave(void);
int  MacNative_mkeyb_take_focus_lost(void);

/* Keyboard viewer helpers */
int MacNative_viewer_label(unsigned vk, unsigned macChar, int modMask, int commandDown,
			   char *name, size_t nameLen);
int MacNative_binding_at(int index, unsigned *macChar, unsigned *needMask,
			 char *name, size_t nameLen);

/* --- mouse --- */
void MacNative_ms_curof(void);
void MacNative_ms_curon(void);
int  MacNative_ms_getdt(void);
void MacNative_ms_init(void);
int  MacNative_ms_limit(int xs, int ys, int xe, int ye);
int  MacNative_ms_pos(int *x, int *y);

/* --- settings / MIDI / help (Mac host) --- */
void MacNative_configure_mac_settings(const char *line);
void MacNative_register_midi_device(const char *str);
void MacNative_apply_midi_port_settings(void);
int  MacNative_save_dls_settings(void);
int  MacNative_save_mac_font(const char *psName);
int  MacNative_save_midi_port_settings(const char *inName, const char *out1, const char *out2,
				       int clock1, int clock2);
int  MacNative_save_thrumode(int on);
const char *MacNative_mac_font_name(void);
void MacNative_open_quick_reference(void);

#ifdef __cplusplus
}
#endif

#endif /* _MAC_NATIVE_H_ */
