/// ANSI escape sequence constants and small terminal helpers.
library;

const String ansiReset = '\x1b[0m';
const String ansiBold = '\x1b[1m';
const String ansiDim = '\x1b[2m';

const String ansiGray = '\x1b[90m';
const String ansiRed = '\x1b[91m';
const String ansiGreen = '\x1b[92m';
const String ansiYellow = '\x1b[93m';
const String ansiBlue = '\x1b[94m';
const String ansiMagenta = '\x1b[95m';
const String ansiCyan = '\x1b[96m';
const String ansiWhite = '\x1b[97m';

const String ansiAltScreenEnter = '\x1b[?1049h';
const String ansiAltScreenExit = '\x1b[?1049l';
const String ansiCursorHide = '\x1b[?25l';
const String ansiCursorShow = '\x1b[?25h';
const String ansiCursorHome = '\x1b[H';
const String ansiClearToEndOfLine = '\x1b[K';
const String ansiClearToEndOfScreen = '\x1b[J';
