/*
  iocs_mouse.c.c

  functions for compatibility to iocslib
  ( containing mouse oriented functions )

  Made by Studio Breeze. 1998

 */

#include "sted.h"

void XSTed_ms_curof(void);
void XSTed_ms_curon(void);
int  XSTed_ms_getdt(void);
void XSTed_ms_init(void);
int  XSTed_ms_limit(int, int, int, int);

/* functions */

void _iocs_ms_curof( void ) {

  if ( displayMode == DISPLAY_MAC_NATIVE ) {
    XSTed_ms_curof();
  }
  return;
}

void _iocs_ms_curon( void ) {

  if ( displayMode == DISPLAY_MAC_NATIVE ) {
    XSTed_ms_curon();
  }
  return;
}

int _iocs_ms_getdt( void ) {

  int ret=0;

  if ( displayMode == DISPLAY_MAC_NATIVE ) {
    ret=XSTed_ms_getdt();
  }
  return ret;
}

void _iocs_ms_init( void ) { 

  if ( displayMode == DISPLAY_MAC_NATIVE ) {
    XSTed_ms_init();
  }
  return;
}

int _iocs_ms_limit( int xs, int ys, int xe, int ye ) {

  int ret=0;

  if ( displayMode == DISPLAY_MAC_NATIVE ) {
    XSTed_ms_limit( xs, ys, xe, ye );
  }

  return ret;
}
