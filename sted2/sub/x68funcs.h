/*
  x68funcs.h

  prototype dec.s for functions compatible to X680x0

  Made by Studio Breeze. 1998

 */

#ifndef _X68FUNCS_H_
#define _X68FUNCS_H_

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

/* variables */

extern int iswindowopened;
extern int iocs_graph_home; /* 0 or 1 */

extern char fnc_func[10][32];
extern char fnc_sfunc[10][32];
extern char fnc_key[12][6];
/* ROLL UP, ROLL DOWN, INS, DEL,
   UP, LEFT, RIGHT, DOWN,
   CLR, HELP, HOME, UNDO */

/* misc functions */
void key_pause(void);

void key_wait(void);
/* True when inkey3's 0xff read would return. Modifier make/break does not count. */
int key_input_ready(void);

void key_mouse_wait(void);


void strmfe( char *, size_t, const char *, const char * );
void b_striS( char *, int, int );
void KNJCTRL( int, int );

/* X-BASIC compatible functions */

double val( char * );
int child( char * );
int dskf( char );
int mspos( int *, int * );
char *dtasc( unsigned int );
char *tmasc( unsigned int );


void fill( int, int, int, int, unsigned int );
void box( int, int, int, int, unsigned int, unsigned int );
int  point( int, int );
void line( int, int, int, int, int, int );
void symbol( int, int, char *, char, char, char, int, char );

/* original functions */

FILE *fopen2( char *, char * );
void STed_system_initialize( int *, char *** );
void sted_select_ui( int *, char *** );
void sted_show_main_window( void );
int sted_is_host_arg( const char * );
extern int sted_saved_argc;
extern char **sted_saved_argv;

/* Finder open / window drop. Wake is returned only from com_sel's own inkey3. */
#define STED_FINDER_WAKE (-1)
void sted_finder_go_live( void );
int sted_finder_take_launch_path( char *dst, size_t n );
int sted_finder_receive( const char *path );
int sted_finder_path_ok( const char *path );
int sted_finder_can_accept( void );
int sted_finder_still_safe( void );
int sted_finder_request_pending( void );
int sted_finder_take_pending( char *dst, size_t n );
void sted_finder_set_confirming( int on );
void sted_main_idle_set( int on );
int sted_main_idle_waiting( void );
/* Depth of screens whose command keys are live. Nested prompts add a block. */
void sted_cmdkey_push( void );
void sted_cmdkey_pop( void );
void sted_cmdkey_block_push( void );
void sted_cmdkey_block_pop( void );
int sted_cmdkey_waiting( void );

static inline void sted_cmdkey_pop_cleanup(int *unused)
{
  (void)unused;
  sted_cmdkey_pop();
}
/* Hold for the whole screen, including follow and redraw, not only the inner wait. */
#define STED_CMDKEY() \
  int sted_cmdkey_scope __attribute__((unused, cleanup(sted_cmdkey_pop_cleanup))) = \
    (sted_cmdkey_push(), 0)

static inline void sted_cmdkey_block_pop_cleanup(int *unused)
{
  (void)unused;
  sted_cmdkey_block_pop();
}
/* Y/N, text, and number entry. The screen id does not change, so block the menu. */
#define STED_CMDKEY_BLOCK() \
  int sted_cmdkey_block_scope __attribute__((unused, cleanup(sted_cmdkey_block_pop_cleanup))) = \
    (sted_cmdkey_block_push(), 0)
/* MIDI menu posts this. The emulator thread runs timtra() on its next wait. */
void sted_reset_sysex_post( void );
void sted_reset_sysex_poll( void );

#endif /* _X68FUNCS_H_ */


#ifdef __cplusplus
}
#endif
