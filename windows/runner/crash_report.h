#ifndef RUNNER_CRASH_REPORT_H_
#define RUNNER_CRASH_REPORT_H_

// Leaves a report when the app closes because of an error, next to the app's
// log (`%APPDATA%\<company>\<product>\logs`, the folder of
// `lib/utils/app_log_io.dart`):
//
// - `lpt_crash_<date>_<time>_<pid>.txt`: the error, the registers, the call
//   stack as `module+offset` and the modules with what identifies their
//   symbols;
// - `lpt_crash_<date>_<time>_<pid>.dmp`: a minidump with the stack of every
//   thread, to open with WinDbg;
// - one line in the log of the day that names the report.
//
// Windows still records the error as before (Event Viewer).
//
// With the environment variable `LPT_CRASH_TEST` the app fails on purpose
// 5 s after it starts (`LPT_CRASH_TEST_SECONDS` changes it), to check that
// the report is written: `thread` fails on a thread of its own, `callback`
// inside a window procedure called by Windows.
void InstallCrashReporter();

// The folder of the log and the reports. Empty before InstallCrashReporter()
// and when the folder could not be created.
const wchar_t* LogDirectory();

// Writes a line in the log of the day, in the format of the app's own
// (`<time> [app] [ERROR] <text>`), for what fails where Dart cannot say it.
// `text` is UTF-8. It does nothing before InstallCrashReporter().
void LogNativeError(const char* text);

#endif  // RUNNER_CRASH_REPORT_H_
