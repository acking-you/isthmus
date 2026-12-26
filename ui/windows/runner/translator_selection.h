#ifndef RUNNER_TRANSLATOR_SELECTION_H_
#define RUNNER_TRANSLATOR_SELECTION_H_

#include "translator.h"

// Fills in what `selection.window`'s focused control says is selected.
// Blocking and slow in some apps: call it on a thread of its own, without
// COM initialized there.
void ReadSelection(Selection& selection);

// The file name of the program that owns `window`, or empty.
std::wstring ProgramOf(HWND window);

#endif  // RUNNER_TRANSLATOR_SELECTION_H_
