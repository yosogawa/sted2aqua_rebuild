/*
  iocs_key.c

  functions for compatibility to iocslib
  ( containing mainly key oriented functions )

  Made by Studio Breeze. 1998

 */

#include "sted.h"


/* key input */

void _iocs_ledmod( int code, int onoff ) {

  if ( displayMode == DISPLAY_MAC_NATIVE ) {
    MacNative_ledmod( code, onoff );
  }

  return;
}

int _iocs_b_keyinp( void ) {

  int ret;

  ret=0;
  if ( displayMode == DISPLAY_MAC_NATIVE ) {
    ret=MacNative_keyinp();
  }

  return ret;
}

int _iocs_b_keysns( void ) {

  int ret;

  ret=0;
  if ( displayMode == DISPLAY_MAC_NATIVE ) {
    ret=MacNative_keysns();
  }

  return ret;
}

int _iocs_b_sftsns( void ) {

  int ret=0;

  if ( displayMode == DISPLAY_MAC_NATIVE ) {
    ret=MacNative_sftsns();
  }
  return ret;
}

int _iocs_bitsns( int group ) {

  int ret=0;

  if ( displayMode == DISPLAY_MAC_NATIVE ) {
    ret = MacNative_bitsns( group );
  }
  return ret;
}
