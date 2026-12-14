/*
 * MIDI Music Composer STed v2.07j : sted.h (header) 1997-07-20 by TURBO
 */

#ifndef _STED_H_
#define _STED_H_

#ifdef __cplusplus
extern "C" {
#endif

#ifdef HAVE_CONFIG_H
# include "config.h"
#endif /* HAVE_CONFIG_H */

#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <stddef.h>
#include <errno.h>
#include <math.h>
#include <ctype.h>
#include <sys/stat.h>

#ifdef HAVE_STRING_H
#  include <string.h>
#endif /* HAVE_STRING_H */

#ifndef STDC_HEADERS
#  ifndef HAVE_STRCHR
#    define strchr index
#    define strrchr rindex
#  endif /* HAVE_STRCHR */
   char *strchr(), *strrchr();
#  ifndef HAVE_MEMCPY
#    define memcpy(d, s, n) bcopy((s), (d), (n))
#    define memmove(d, s, n) bcopy((s), (d), (n))
#  endif
#endif

#ifdef HAVE_FCNTL_H
#  include <fcntl.h>
#endif /* HAVE_FCNTL_H */

#ifdef HAVE_UNISTD_H
#  include <sys/types.h>
#  include <unistd.h>
#endif /* HAVE_UNISTD_H */

#ifndef HAVE_SYS_TIME_H
#  include <time.h>
#else /* HAVE_SYS_TIME */
#  ifdef TIME_WITH_SYS_TIME
#    include <time.h>
#  endif /* TIME_WITH_SYS_TIME */
#  include <sys/time.h>
#endif

#include <sys/types.h>
#ifdef HAVE_SYS_WAIT_H
#  include <sys/wait.h>
#endif /* HAVE_SYS_WAIT_H */
#ifndef WEXITSTATUS
#  define WEXITSTATUS(stat_val) ((unsigned)(stat_val) >> 8)
#endif /* WEXITSTATUS */
#ifndef WIFEXITED
#  define WIFEXITED(stat_val) (((stat_val) & 255) == 0)
#endif /* WIFEXITED */

#ifdef HAVE_DIRENT_H
#  include <dirent.h>
#  define NAMLEN(dirent) strlen((dirent)->d_name)
#else
#  define dirent direct
#  define NAMLEN(dirent) (dirent)->d_namlen
#  ifdef HAVE_SYS_NDIR_H
#    include <sys/ndir.h>
#  endif
#  ifdef HAVE_SYS_DIR_H
#    include <sys/dir.h>
#  endif
#  ifdef HAVE_NDIR_H
#    include <ndir.h>
#  endif
#endif /* HAVE_DIRENT_H */


#include "version.h"
#include "machin.h"

#include "iocslib.h"
#include "doslib.h"
#include "graph.h"
#include "rcddef.h"
#include "sub/x68funcs.h"
#include "sub/midi_in.h"
#include "disp.h"
#include "edit.h"
#include "visual.h"
#include "trkset.h"
#include "key_sub.h"
#include "redit.h"
#include "edits.h"
#include "track.h"
#include "file.h"
#include "assign.h"
#include "sub/encoding.h"

void rcd_check( void );
void rcd_open_device( void );
extern struct RCD_HEAD	*rcd;

/* etc */
/* May.26.2003 Toshi Nagata: add _extern to avoid multiple definition of variables */
/* 2015.3.21. Toshi Nagata: path length 128 -> PATHLEN */
#define PATHLEN 4096
/* path_set prefixes a drive letter ("A:", 2 bytes) on Human68k-style OSes.
   macOS paths have no drive letter, so the prefix and the extra bytes are off. */
#if defined(__APPLE__)
#define PATH_DRIVE_EXTRA 0
#else
#define PATH_DRIVE_EXTRA 2
#endif
#ifdef DEFINE_EXTERN_VARIABLES
#define _extern
#else
#define _extern extern
#endif
_extern char	hlp_path[PATHLEN * 2];			/* help file path & name	*/
_extern char	fon_path[PATHLEN * 2];			/* font file path & name	*/

_extern char	def_path[PATHLEN * 2 + PATH_DRIVE_EXTRA];	/* .def path name		*/
_extern char	rcp_path[PATHLEN + PATH_DRIVE_EXTRA];	/* .rcp path name		*/
_extern char	prt_path[PATHLEN + PATH_DRIVE_EXTRA];	/* .prt path name		*/
_extern char	trk_path[PATHLEN + PATH_DRIVE_EXTRA];	/* .trk path name		*/

_extern char	def_file[PATHLEN * 2 + PATH_DRIVE_EXTRA];	/* .def file name		*/
_extern char	def_file_a[PATHLEN * 2 + PATH_DRIVE_EXTRA];	/* cnf #def_file_a	*/
_extern char	def_file_b[PATHLEN * 2 + PATH_DRIVE_EXTRA];	/* cnf #def_file_b	*/
_extern char	rcp_file[PATHLEN];			/* .rcp file name		*/
_extern char	prt_file[PATHLEN];			/* .prt file name		*/
_extern char	trk_file[PATHLEN];			/* .trk file name		*/

_extern char	repl[PATHLEN];			/* replace string		*/
_extern char	delt[PATHLEN];			/* delete string		*/
_extern char	srch[PATHLEN];			/* find string			*/

_extern char	repl_t[26*6][40];
_extern char	repl_d[26*6][50];

_extern int	tr_step[36];			/* track total step temp	*/
_extern int	tr_alc[36];			/* track aloc size		*/
_extern int	tr_len[36];			/* track used size		*/
_extern int	tr_pos[36][2][4];		/* track cursor position	*/
_extern int	tag[26+2][4];			/* tag jamp list buffer		*/

_extern int	es,ecode,scyp;			/* input subroutine exit code	*/

_extern int	btrack;				/* track set top track		*/
_extern int	track,track1,track2;		/* edit track no.		*/
_extern int	edit_scr;			/* 0=l_track 1=r_track 2=rhythm	*/
_extern int	cmdflag,cnfflag,mdlflag;	/* STed2 system flag		*/
_extern int	poft;

_extern int	TRACK_SIZE,work_size;		/* buffer size			*/
_extern int	buff_size,buff_free,buff_max;
_extern int	cpcy,cpadd,cplen;
_extern int	cpleng,rcpf,rcplen;		/* copy flag			*/

_extern void	*ErrorTrap_Old;			/* err trap vecter/flag		*/
_extern int	ErrFlag;

/* cnf */
_extern char	comment[64];			/* comment			*/

_extern int	tm_lag;				/* graphic rewrite time lag	*/
_extern char	inpmode;			/* editor input mode		*/
_extern char	grpmode;			/* editor graphic mode		*/
_extern char	thrumode;			/* edit midi in thru mode	*/
_extern int	rec_getch,rec_putmd;		/* recoding ch./put mode	*/

_extern int	vis_reso;			/**/

_extern uint8_t	rfilt[32][4];		/* record filter */
_extern uint8_t	pfilt[32][4];		/* play   filter */

_extern char	mplay[16][16];
_extern int	palet_dat[16];

_extern uint8_t	keyst_table[2][128];	/* key# -> st/gt convert table	*/
_extern uint8_t	stgt_tbl[60];		/* f.key -> st/gt table		*/

_extern char	rhy_vel[16];

_extern char	chcom_s[26*2][2][50];		/* child command comment	*/
_extern char	chcom_c[26*2][2][16];		/* child command parameter	*/

/* def */
_extern char	module[64];			/* #module= (compat only; not chip)	*/
/* Port chip labels come from #id= (stored). Max useful length ~22. */
extern char	module_id[64];			/* port A #id= string (defload.c) */
extern char	module_id_b[64];		/* port B #id= string (defload.c) */

_extern int	lsp_wait;			/* last para. transfer wait	*/
_extern int	bend_range;			/* piche bend range		*/

_extern char	tim_asin[33];			/* tone list channle assign	*/
extern char	tim_asin2[33];			/* DEF #group_a/#group_b (defined in defload.c) */
enum { /* MIDI output ports. MIDI_PORT_A / MIDI_PORT_B are set_midi_output_port indexes. */
    MIDI_PORT_A = 0,
    MIDI_PORT_B = 1,
    MIDI_PORT_NUM
};
enum { /* UNIT SEL: which port(s) receive the loaded DEF. 0=A, 1=B, 2=A&B */
    DEF_SCOPE_A = 0,
    DEF_SCOPE_B = 1,
    DEF_SCOPE_AB = 2
};
extern int	def_load_scope;			/* defined in defload.c */
extern int	def_sel_scope;			/* last DEFINE open-panel choice (select.c) */
#define TIM_PART_MAX	400			/* tim_head / tim_sym / tim_top	*/
#define TIM_NAME_MAX	(80*128)		/* tim_name entries		*/
#define TIM_NAME_WIDTH	15			/* bytes per tone name		*/
_extern char	tim_head[TIM_PART_MAX][24];	/* tone list title		*/
_extern char	tim_sym[TIM_PART_MAX][8];	/* tone list symbol		*/
_extern char	tim_name[TIM_NAME_MAX][TIM_NAME_WIDTH];	/* tone name buffer	*/
_extern int16_t	tim_top[TIM_PART_MAX];		/* tone name buffer address	*/

_extern char	card_name[21][64];		/* pcm card name list		*/
_extern char	card_no[2];			/* used pcm card no.		*/

_extern int16_t	gs_bank[18*128];		/* gs bank part no.(8+1 group)	*/
_extern int16_t	gs_mode[18];			/* gs bank mode    (8+1 group)	*/

/* XG expand / GM2 expand
 * Address table from the def file. CC#0 (MSB) and CC#32 (LSB) select a
 * 128-name part. GS defs leave expand_map at 0 and keep using gs_bank.
 * expand_owner is the melody part (7/9/11/13) that may see the row.
 * 0 means every melody part, which is what a one-port def writes.
 * Two ports do not share a bank number: part 7 and part 9 can both have 0.
 */
#define EXPAND_BANK_MAX 128
_extern unsigned char	expand_msb[EXPAND_BANK_MAX];
_extern unsigned char	expand_lsb[EXPAND_BANK_MAX];
_extern unsigned char	expand_owner[EXPAND_BANK_MAX];
_extern int16_t		expand_part[EXPAND_BANK_MAX];	/* 1-based part	*/
_extern int		expand_bank_n;
_extern int		expand_map;		/* 1 once #bank or #rbank is seen */
_extern int		expand_lsb_pick;	/* tone list LSB, -1 if unused */

_extern char	rhy_stest[8];			/* rhythm sound test ch. & para	*/
_extern char	rec_met[10];			/* recording metoro tone	*/

_extern uint8_t	init_exc_data[MIDI_PORT_NUM][258];	/* init exclusive, per port	*/

/*** rcp format head parameter ***/
_extern char	mtitle[65];			/* music title			*/
_extern char	memo[12][29];			/* memo				*/
_extern int	tbase,mtempo;
_extern int     beat1,beat2,bkey,pbias;		/* common parameter		*/
_extern char	cm6_file[PATHLEN],gsd_file[PATHLEN];	/* control file name	*/

_extern char	rhyna[32][15];			/* rhythm assign name		*/
_extern uint8_t	rhyno[32][2];		/* rhythm assign key & gate	*/

_extern char	user_exc_memo[8][25];		/* user exclusive memo		*/
_extern uint8_t	user_exc_data[8][24];	/* user exclusive data		*/

_extern uint8_t	trno[36];		/* track no.			*/
_extern uint8_t	trmod[36];		/* track play mode		*/
_extern uint8_t	trrhy[36];		/* track rhythm sw.		*/
_extern uint8_t	mch[36];		/* track midi ch.		*/
_extern int8_t	trkey[36];		/* track key shift		*/
_extern int8_t	trst[36];		/* track st shift		*/
_extern char	trkmemo[36][37];		/* track comment		*/

/* RCP layout (Recomposer PC98 V2). Stored track size includes the header. */
#define RCP_FILE_HEADER_SIZE	1414	/* song header before tracks	*/
#define RCP_TRACK_HEADER_SIZE	44	/* per-track header		*/
#define RCP_EVENT_SIZE		4	/* one event; min body = EOT	*/
#define RCP_EOT			0xfe	/* end-of-track event		*/

/* buffer */
_extern uint8_t	lcbuf[1024*4+4];	/* delete line buffer		*/
_extern uint8_t	rlcbuf[132];		/* delete rhythm line buffer	*/
_extern uint8_t	cm6[22601],gsd[4096];	/* control file buffer		*/
_extern uint8_t	hed[RCP_FILE_HEADER_SIZE];	/* rcp header temporary	*/

_extern uint8_t	*trk[36];		/* track buffer pointer		*/
_extern uint8_t	*cpbuf;			/* track copy buffer		*/
_extern uint8_t	*rcpbuf;		/* rhythm track copy buffer	*/
_extern uint8_t	*dat;			/* temporary & recording buffer	*/
_extern uint8_t	*dat2;			/* temporary			*/

/* the following variables is only PC version available */

typedef enum {
  DISPLAY_MAC_NATIVE = 0,   /* macOS AppKit / Cocoa path */
  DISPLAY_SDL3 = 1          /* SDL3 path (planned) */
} DisplayMode;
extern DisplayMode displayMode;
/* Practical cap for player/port/font/display names (not an OS API max). */
#define STED_NAMEBUF 1024
extern char disp_text[1024];            /* SJIS → display conversion buffer */
extern char *disp_codeset;              /* locale codeset for display; RCP text stays SJIS */
extern char player_name[STED_NAMEBUF];          /* midi player name */
extern char midi_port_name[STED_NAMEBUF];       /* midi_port device name */
extern char font_name[STED_NAMEBUF];            /* X font set name */
extern int player_flag;                 /* is player able to play only SMF? */

extern char s_sted_default_path[PATHLEN];	/* Jun.01.2003 Toshi Nagata */

#include "sted_keysym.h"
#include "rc_converters/itor.h"

int STed_MeasureConversion( int track );
/* 1 when bar slot 1 has no steps (a leading barline). */
int STed_LeadingBarEmpty( int track );
void Exit(int);
#define exit Exit

/*  2015.3.26. Toshi Nagata  */
/* def_scope_out: if non-NULL on DEFINE open, panel shows A/B/A&B; filled 0/1/2. */
void MacSelectFile(char *fna, char *path, int is_save, const char *mes, const char *ext,
		   int *def_scope_out);
void MacErrorBox(const char *mes, int icon);
void line_input(char *buf, int len);
/* down: pixels toward the bottom of the screen. 0 is the usual place. */
void line_input_down(char *buf, int len, int down);
/* Soft keyboard emulator (m_keyb): hold-state BITSNS only while inside. */
void XSTed_mkeyb_enter(void);
void XSTed_mkeyb_leave(void);
int  XSTed_mkeyb_take_focus_lost(void);
/*  End Toshi Nagata  */

extern int disp_conv;
/* SJIS RCP text → locale for X11/curses. Mac kanji ROM blit does not use this. */
char *sted_to_locale_display(char *s);

void form3(void);
void logo(int y);
void module_chip_b_clear(int y);
int  option(int md, int sm);
int  option2(int md, int sm, int ad, int ew);
void load_sub(int sh);
void memo_ed(int sh);
void form2(void);
void trk_dat(void);
void rcp_dat(void);


int  option22(int md, int sm, int ad, int ew);

char *mdinport(void);
void sted_redraw_midi_in(void);
void sted_redraw_sync_mode(void);
void sted_redraw_thru_mode(void);
/* INT/EXT for the clock, the recording mirror, and MidiSyncExt. */
void sted_set_sync_mode(int ext);
/* ON/OFF in thrumode and #thrumode= in sted2.cnf. */
void sted_toggle_thru_mode(void);
void save_sub(int sh);
int  option_read(char *env_option);
void form(void);
void sted_release_notes(void);
void end_proc(void);

void dpl(int a);
int exe(char *cmd);
void tpl(int a);
#if defined(__APPLE__)
/* NSDocumentDirectory, including a Documents folder moved to iCloud. 0 on success. */
int sted_default_documents_path(char *buf, size_t n);
/* Contents/Resources/sted2.fon. 0 on success. */
int sted_bundled_fon_path(char *buf, size_t n);
/* Open Mac Help Viewer on the quick-reference page (sted2_hlp.html). */
void XSTed_open_quick_reference(void);
#endif


#ifdef __cplusplus
}
#endif

void XSTed_configure_mac_settings(const char *line);
int XSTed_save_dls_settings(void);
int XSTed_save_mac_font(const char *psName);
int XSTed_save_midi_port_settings(const char *inName, const char *out1, const char *out2, int clock1, int clock2);
void XSTed_apply_midi_port_settings(void);
const char *XSTed_mac_font_name(void);

#endif /* _STED_H_ */
