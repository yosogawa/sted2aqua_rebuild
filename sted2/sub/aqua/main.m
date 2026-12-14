//
//  main.m
//  STed2_aqua2
//
//  Created by Toshi Nagata on 15/03/19.
//  Copyright 2015 __MyCompanyName__. All rights reserved.
//

#import <Cocoa/Cocoa.h>

#include "sted.h"
extern int sted_saved_argc;
extern char **sted_saved_argv;
extern void sted_select_ui(int *argc, char ***argv);

int main(int argc, char *argv[])
{
    sted_select_ui(&argc, &argv);
    sted_saved_argc = argc;
    sted_saved_argv = argv;
    return NSApplicationMain(argc, (const char **)argv);
}
