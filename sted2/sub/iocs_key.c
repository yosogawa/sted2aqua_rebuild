/*
  iocs_key.c

  functions for compatibility to iocslib
  ( containing mainly key oriented functions )

  Made by Studio Breeze. 1998

 */

#include "sted.h"


int  XSTed_keyinp(void);
int  XSTed_sftsns(void);
int  XSTed_bitsns(int);
int  XSTed_keysns(void);
void XSTed_ledmod(int, int);


/* key input */

void _iocs_ledmod( int code, int onoff ) {

  if ( displayMode == DISPLAY_MAC_NATIVE ) {
    XSTed_ledmod( code, onoff );
  }

  return;
}

int _iocs_b_keyinp( void ) {

  int ret;

  ret=0;
  if ( displayMode == DISPLAY_MAC_NATIVE ) {
    ret=XSTed_keyinp();
  }

  return ret;
}

int _iocs_b_keysns( void ) {

  int ret;

  ret=0;
  if ( displayMode == DISPLAY_MAC_NATIVE ) {
    ret=XSTed_keysns();
  }

  return ret;
}

int _iocs_b_sftsns( void ) {

  int ret=0;

  if ( displayMode == DISPLAY_MAC_NATIVE ) {
    ret=XSTed_sftsns();
  }
  return ret;
}

int _iocs_bitsns( int group ) {

  int ret=0;

  if ( displayMode == DISPLAY_MAC_NATIVE ) {
    ret = XSTed_bitsns( group );
  }
  return ret;
}
