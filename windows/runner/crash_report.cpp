#include "crash_report.h"

#include <windows.h>

#include <dbghelp.h>
#include <shlobj.h>
#include <stdio.h>

namespace {

// The handler runs in a process that has just failed, so it takes no memory
// from the heap and loads no library: all it needs is prepared when the app
// starts and kept here.

typedef BOOL(WINAPI* MiniDumpWriteDumpFunction)(
    HANDLE, DWORD, HANDLE, MINIDUMP_TYPE, PMINIDUMP_EXCEPTION_INFORMATION,
    PMINIDUMP_USER_STREAM_INFORMATION, PMINIDUMP_CALLBACK_INFORMATION);

const int kPathLength = MAX_PATH + 80;
const int kMaxFrames = 96;
const int kMaxModules = 24;
const DWORD kDumpTimeoutMs = 15000;

// The folder of the reports, without the last separator. Empty: no reports.
wchar_t g_directory[MAX_PATH];
MiniDumpWriteDumpFunction g_write_dump = nullptr;
LPTOP_LEVEL_EXCEPTION_FILTER g_previous_filter = nullptr;
volatile LONG g_reporting = 0;

char g_text[24 * 1024];
size_t g_length = 0;
CONTEXT g_context;
HMODULE g_modules[kMaxModules];
int g_module_count = 0;
wchar_t g_report_path[kPathLength];
wchar_t g_dump_path[kPathLength];
wchar_t g_log_path[kPathLength];
EXCEPTION_POINTERS* g_dump_pointers = nullptr;
DWORD g_dump_thread_id = 0;

// The crash test: where it writes (never a valid address), whether it fails
// inside a window procedure and how long it waits before it fails.
volatile int* volatile g_nowhere = nullptr;
bool g_crash_test_in_callback = false;
DWORD g_crash_test_wait = 5000;

int Length(const wchar_t* text) {
  int length = 0;
  while (text[length] != 0) {
    ++length;
  }
  return length;
}

// Copies `text` to `target`, which holds `capacity` characters with the
// final zero, and cuts what does not fit.
void Copy(wchar_t* target, const wchar_t* text, int capacity) {
  int i = 0;
  for (; i + 1 < capacity && text[i] != 0; ++i) {
    target[i] = text[i];
  }
  if (capacity > 0) {
    target[i] = 0;
  }
}

void Append(wchar_t* target, const wchar_t* text, int capacity) {
  const int length = Length(target);
  Copy(target + length, text, capacity - length);
}

bool Equal(const wchar_t* a, const wchar_t* b) {
  int i = 0;
  while (a[i] != 0 && a[i] == b[i]) {
    ++i;
  }
  return a[i] == b[i];
}

// The name of a file without its folder.
const wchar_t* BaseName(const wchar_t* path) {
  const wchar_t* start = path;
  for (const wchar_t* p = path; *p != 0; ++p) {
    if (*p == L'\\' || *p == L'/') {
      start = p + 1;
    }
  }
  return start;
}

void Put(const char* text) {
  while (*text != 0 && g_length + 1 < sizeof(g_text)) {
    g_text[g_length++] = *text++;
  }
}

void PutHex(DWORD64 value, int min_digits) {
  char digits[17];
  int count = 0;
  do {
    digits[count++] = "0123456789abcdef"[value & 0xf];
    value >>= 4;
  } while (value != 0 && count < 16);
  while (count < min_digits && count < 16) {
    digits[count++] = '0';
  }
  char text[17];
  for (int i = 0; i < count; ++i) {
    text[i] = digits[count - 1 - i];
  }
  text[count] = 0;
  Put(text);
}

void PutDecimal(DWORD64 value, int min_digits) {
  char digits[21];
  int count = 0;
  do {
    digits[count++] = static_cast<char>('0' + value % 10);
    value /= 10;
  } while (value != 0 && count < 20);
  while (count < min_digits && count < 20) {
    digits[count++] = '0';
  }
  char text[21];
  for (int i = 0; i < count; ++i) {
    text[i] = digits[count - 1 - i];
  }
  text[count] = 0;
  Put(text);
}

void PutWide(const wchar_t* text) {
  char utf8[3 * MAX_PATH];
  if (WideCharToMultiByte(CP_UTF8, 0, text, -1, utf8,
                          static_cast<int>(sizeof(utf8)), nullptr,
                          nullptr) > 0) {
    Put(utf8);
  }
}

// The file name of a module, without its folder. Empty when it has none.
// `name` holds MAX_PATH characters.
void ModuleName(HMODULE handle, wchar_t* name) {
  wchar_t path[MAX_PATH];
  name[0] = 0;
  const DWORD written = GetModuleFileNameW(handle, path, MAX_PATH);
  if (written == 0 || written >= MAX_PATH) {
    return;
  }
  Copy(name, BaseName(path), MAX_PATH);
}

// Writes an address of the process as `module.dll+0x1234`, which is what the
// symbols of the module turn into a function, and remembers the module.
void PutAddress(DWORD64 address) {
  HMODULE handle = nullptr;
  wchar_t name[MAX_PATH];
  name[0] = 0;
  if (GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS |
                             GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
                         reinterpret_cast<LPCWSTR>(address), &handle) &&
      handle != nullptr) {
    ModuleName(handle, name);
  }
  if (name[0] == 0) {
    // Not in a module: compiled Dart code, or an address that is not code.
    Put("0x");
    PutHex(address, 16);
    return;
  }
  PutWide(name);
  Put("+0x");
  PutHex(address - reinterpret_cast<DWORD64>(handle), 1);
  for (int i = 0; i < g_module_count; ++i) {
    if (g_modules[i] == handle) {
      return;
    }
  }
  if (g_module_count < kMaxModules) {
    g_modules[g_module_count++] = handle;
  }
}

#if defined(_M_X64) || defined(__x86_64__)

void PutRegister(const char* name, DWORD64 value) {
  Put(name);
  Put("=");
  PutHex(value, 16);
}

void PutRegisters(const CONTEXT& context) {
  PutRegister("  rax", context.Rax);
  PutRegister(" rbx", context.Rbx);
  PutRegister(" rcx", context.Rcx);
  PutRegister(" rdx", context.Rdx);
  PutRegister("\r\n  rsi", context.Rsi);
  PutRegister(" rdi", context.Rdi);
  PutRegister(" rbp", context.Rbp);
  PutRegister(" rsp", context.Rsp);
  PutRegister("\r\n  r8 ", context.R8);
  PutRegister(" r9 ", context.R9);
  PutRegister(" r10", context.R10);
  PutRegister(" r11", context.R11);
  PutRegister("\r\n  r12", context.R12);
  PutRegister(" r13", context.R13);
  PutRegister(" r14", context.R14);
  PutRegister(" r15", context.R15);
  PutRegister("\r\n  rip", context.Rip);
  Put(" eflags=");
  PutHex(context.EFlags, 8);
  Put("\r\n");
}

// The calls that led to the error, the innermost first, walked from the
// state of the thread when it failed.
void PutStackFrames(const CONTEXT& start) {
  g_context = start;
  for (int frame = 0; frame < kMaxFrames; ++frame) {
    Put("  ");
    PutDecimal(static_cast<DWORD64>(frame), 2);
    Put(" ");
    PutAddress(g_context.Rip);
    Put("\r\n");

    DWORD64 image_base = 0;
    PRUNTIME_FUNCTION function =
        RtlLookupFunctionEntry(g_context.Rip, &image_base, nullptr);
    if (function == nullptr) {
      // A function without a frame, or a call to an address that is not
      // code: the address to go back to is at the top of the stack.
      DWORD64 return_address = 0;
      SIZE_T read = 0;
      if (!ReadProcessMemory(GetCurrentProcess(),
                             reinterpret_cast<LPCVOID>(g_context.Rsp),
                             &return_address, sizeof(return_address), &read) ||
          read != sizeof(return_address)) {
        break;
      }
      g_context.Rip = return_address;
      g_context.Rsp += sizeof(DWORD64);
    } else {
      PVOID handler_data = nullptr;
      DWORD64 establisher_frame = 0;
      RtlVirtualUnwind(UNW_FLAG_NHANDLER, image_base, g_context.Rip, function,
                       &g_context, &handler_data, &establisher_frame, nullptr);
    }
    if (g_context.Rip == 0) {
      break;
    }
  }
}

void PutStack(const CONTEXT& start) {
#if defined(_MSC_VER)
  __try {
    PutStackFrames(start);
  } __except (EXCEPTION_EXECUTE_HANDLER) {
    Put("  (the rest of the stack could not be read)\r\n");
  }
#else
  PutStackFrames(start);
#endif
}

#else

void PutRegisters(const CONTEXT&) {}

void PutStack(const CONTEXT&) {
  Put("  (the stack is only written in 64-bit builds for x64)\r\n");
}

#endif

// What tells which symbols belong to each module of the stack.
void PutModules() {
  for (int i = 0; i < g_module_count; ++i) {
    const BYTE* base = reinterpret_cast<const BYTE*>(g_modules[i]);
    const IMAGE_DOS_HEADER* dos =
        reinterpret_cast<const IMAGE_DOS_HEADER*>(base);
    wchar_t name[MAX_PATH];
    ModuleName(g_modules[i], name);
    Put("  ");
    PutWide(name);
    Put(" base=0x");
    PutHex(reinterpret_cast<DWORD64>(base), 16);
    if (dos->e_magic == IMAGE_DOS_SIGNATURE) {
      const IMAGE_NT_HEADERS* nt =
          reinterpret_cast<const IMAGE_NT_HEADERS*>(base + dos->e_lfanew);
      if (nt->Signature == IMAGE_NT_SIGNATURE) {
        Put(" size=0x");
        PutHex(nt->OptionalHeader.SizeOfImage, 1);
        Put(" timestamp=0x");
        PutHex(nt->FileHeader.TimeDateStamp, 8);
      }
    }
    Put("\r\n");
  }
}

void PutException(const EXCEPTION_RECORD* record) {
  for (int depth = 0; record != nullptr && depth < 4; ++depth) {
    Put(depth == 0 ? "exception: 0x" : "caused by: 0x");
    PutHex(record->ExceptionCode, 8);
    Put(" at ");
    PutAddress(reinterpret_cast<DWORD64>(record->ExceptionAddress));
    Put("\r\n");
    if ((record->ExceptionCode == EXCEPTION_ACCESS_VIOLATION ||
         record->ExceptionCode == EXCEPTION_IN_PAGE_ERROR) &&
        record->NumberParameters >= 2) {
      const ULONG_PTR kind = record->ExceptionInformation[0];
      Put(kind == 0 ? "  reading" : kind == 1 ? "  writing" : "  executing");
      Put(" address 0x");
      PutHex(record->ExceptionInformation[1], 16);
      Put("\r\n");
    }
    record = record->ExceptionRecord;
  }
}

void AppendWide(wchar_t* path, const wchar_t* text) {
  Append(path, text, kPathLength);
}

// Appends a number in decimal with at least `digits` digits.
void AppendNumber(wchar_t* path, DWORD value, int digits) {
  wchar_t reversed[11];
  int count = 0;
  do {
    reversed[count++] = static_cast<wchar_t>(L'0' + value % 10);
    value /= 10;
  } while (value != 0 && count < 10);
  while (count < digits && count < 10) {
    reversed[count++] = L'0';
  }
  wchar_t text[11];
  for (int i = 0; i < count; ++i) {
    text[i] = reversed[count - 1 - i];
  }
  text[count] = 0;
  AppendWide(path, text);
}

// `<folder>\<prefix><yyyy>-<mm>-<dd>`
void StartPath(wchar_t* path, const wchar_t* prefix, const SYSTEMTIME& now) {
  Copy(path, g_directory, kPathLength);
  AppendWide(path, L"\\");
  AppendWide(path, prefix);
  AppendNumber(path, now.wYear, 4);
  AppendWide(path, L"-");
  AppendNumber(path, now.wMonth, 2);
  AppendWide(path, L"-");
  AppendNumber(path, now.wDay, 2);
}

void PutTime(const SYSTEMTIME& now) {
  PutDecimal(now.wYear, 4);
  Put("-");
  PutDecimal(now.wMonth, 2);
  Put("-");
  PutDecimal(now.wDay, 2);
  Put("T");
  PutDecimal(now.wHour, 2);
  Put(":");
  PutDecimal(now.wMinute, 2);
  Put(":");
  PutDecimal(now.wSecond, 2);
  Put(".");
  PutDecimal(now.wMilliseconds, 3);
}

// Writes at the end of a file, which is created if it is not there.
void WriteBytes(const wchar_t* path, const char* bytes, DWORD length) {
  // The log of the day is locked by the app for the instant of each line.
  for (int attempt = 0; attempt < 5; ++attempt) {
    HANDLE file = CreateFileW(
        path, FILE_APPEND_DATA,
        FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, nullptr,
        OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (file != INVALID_HANDLE_VALUE) {
      DWORD written = 0;
      const BOOL done = WriteFile(file, bytes, length, &written, nullptr);
      CloseHandle(file);
      if (done) {
        return;
      }
    }
    Sleep(2);
  }
}

// Writes what is in g_text.
void WriteText(const wchar_t* path) {
  WriteBytes(path, g_text, static_cast<DWORD>(g_length));
}

DWORD WINAPI WriteDump(LPVOID) {
  HANDLE file = CreateFileW(g_dump_path, GENERIC_WRITE, 0, nullptr,
                            CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (file == INVALID_HANDLE_VALUE) {
    return 1;
  }
  MINIDUMP_EXCEPTION_INFORMATION failure;
  failure.ThreadId = g_dump_thread_id;
  failure.ExceptionPointers = g_dump_pointers;
  failure.ClientPointers = FALSE;
  // The stack of every thread and the modules, not the memory of the app.
  const MINIDUMP_TYPE type = static_cast<MINIDUMP_TYPE>(
      MiniDumpNormal | MiniDumpWithThreadInfo | MiniDumpWithUnloadedModules);
  const BOOL done =
      g_write_dump(GetCurrentProcess(), GetCurrentProcessId(), file, type,
                   &failure, nullptr, nullptr);
  CloseHandle(file);
  if (!done) {
    DeleteFileW(g_dump_path);
    return 1;
  }
  return 0;
}

void WriteReport(EXCEPTION_POINTERS* pointers) {
  SYSTEMTIME now;
  GetLocalTime(&now);
  const DWORD pid = GetCurrentProcessId();

  // lpt_crash_<date>_<hhmmss>_<pid>
  StartPath(g_report_path, L"lpt_crash_", now);
  AppendWide(g_report_path, L"_");
  AppendNumber(g_report_path, now.wHour, 2);
  AppendNumber(g_report_path, now.wMinute, 2);
  AppendNumber(g_report_path, now.wSecond, 2);
  AppendWide(g_report_path, L"_");
  AppendNumber(g_report_path, pid, 1);
  Copy(g_dump_path, g_report_path, kPathLength);
  AppendWide(g_report_path, L".txt");
  AppendWide(g_dump_path, L".dmp");
  StartPath(g_log_path, L"lpt_", now);
  AppendWide(g_log_path, L".log");

  const wchar_t* report_name = BaseName(g_report_path);

  g_length = 0;
  Put("Lab Protocol Timer " FLUTTER_VERSION ": the app closed because of an "
      "error\r\n");
  Put("time: ");
  PutTime(now);
  Put("\r\npid: ");
  PutDecimal(pid, 1);
  Put("  thread: ");
  PutDecimal(GetCurrentThreadId(), 1);
  Put("\r\n");
  PutException(pointers->ExceptionRecord);
  Put("registers:\r\n");
  PutRegisters(*pointers->ContextRecord);
  Put("stack:\r\n");
  PutStack(*pointers->ContextRecord);
  Put("modules:\r\n");
  PutModules();
  WriteText(g_report_path);

  // One line in the log of the day, in the format of its other lines.
  g_length = 0;
  PutTime(now);
  Put(" [app] [ERROR] La app se cerr\xc3\xb3 por un error: 0x");
  PutHex(pointers->ExceptionRecord->ExceptionCode, 8);
  Put(" en ");
  PutAddress(
      reinterpret_cast<DWORD64>(pointers->ExceptionRecord->ExceptionAddress));
  Put(". Informe: ");
  PutWide(report_name);
  Put("\n");
  WriteText(g_log_path);

  // The dump is written by another thread, so that it holds this one as it
  // was, and it is not waited for longer than a few seconds.
  if (g_write_dump != nullptr) {
    g_dump_pointers = pointers;
    g_dump_thread_id = GetCurrentThreadId();
    HANDLE thread = CreateThread(nullptr, 0, WriteDump, nullptr, 0, nullptr);
    if (thread != nullptr) {
      WaitForSingleObject(thread, kDumpTimeoutMs);
      CloseHandle(thread);
    }
  }
}

LONG WINAPI OnUnhandledException(EXCEPTION_POINTERS* pointers) {
  // Only the first error of the process: what comes after it is its
  // consequence.
  if (pointers != nullptr && pointers->ExceptionRecord != nullptr &&
      pointers->ContextRecord != nullptr && g_directory[0] != 0 &&
      InterlockedExchange(&g_reporting, 1) == 0) {
    WriteReport(pointers);
  }
  if (g_previous_filter != nullptr) {
    return g_previous_filter(pointers);
  }
  return EXCEPTION_CONTINUE_SEARCH;
}

// A value of the version resource of the app, as path_provider reads it to
// name the folder of the app's data. Empty when it is not there.
void VersionValue(const BYTE* info, const wchar_t* key, wchar_t* value,
                  int length) {
  value[0] = 0;
  const wchar_t* const sections[] = {L"\\StringFileInfo\\040904e4\\",
                                     L"\\StringFileInfo\\040904b0\\"};
  for (const wchar_t* section : sections) {
    wchar_t query[96];
    Copy(query, section, 96);
    Append(query, key, 96);
    LPVOID found = nullptr;
    UINT found_length = 0;
    if (VerQueryValueW(info, query, &found, &found_length) &&
        found != nullptr && found_length > 0) {
      Copy(value, static_cast<const wchar_t*>(found), length);
      break;
    }
  }
  // As path_provider does: no character that a folder cannot have, and no
  // space or dot at the end.
  for (wchar_t* p = value; *p != 0; ++p) {
    if (*p == L'<' || *p == L'>' || *p == L':' || *p == L'"' || *p == L'/' ||
        *p == L'\\' || *p == L'|' || *p == L'?' || *p == L'*') {
      *p = L'_';
    }
  }
  for (int end = Length(value); end > 0; --end) {
    if (value[end - 1] != L' ' && value[end - 1] != L'.') {
      break;
    }
    value[end - 1] = 0;
  }
}

// `%APPDATA%\<company>\<product>\logs`, created if it is not there.
bool FindDirectory() {
  wchar_t executable[MAX_PATH];
  const DWORD executable_length =
      GetModuleFileNameW(nullptr, executable, MAX_PATH);
  if (executable_length == 0 || executable_length >= MAX_PATH) {
    return false;
  }

  wchar_t company[128];
  wchar_t product[128];
  company[0] = 0;
  product[0] = 0;
  static BYTE info[8192];
  DWORD unused = 0;
  const DWORD info_size = GetFileVersionInfoSizeW(executable, &unused);
  if (info_size != 0 && info_size <= sizeof(info) &&
      GetFileVersionInfoW(executable, 0, info_size, info)) {
    VersionValue(info, L"CompanyName", company, 128);
    VersionValue(info, L"ProductName", product, 128);
  }
  if (product[0] == 0) {
    // The name of the executable without its folder and extension.
    Copy(product, BaseName(executable), 128);
    for (int end = Length(product); end > 0; --end) {
      if (product[end - 1] == L'.') {
        product[end - 1] = 0;
        break;
      }
    }
  }

  // The folder path_provider calls RoamingAppData.
  wchar_t directory[MAX_PATH];
  if (FAILED(SHGetFolderPathW(nullptr, CSIDL_APPDATA, nullptr,
                              SHGFP_TYPE_CURRENT, directory))) {
    return false;
  }
  if (Length(directory) + Length(company) + Length(product) + 8 >= MAX_PATH) {
    return false;
  }
  if (company[0] != 0) {
    Append(directory, L"\\", MAX_PATH);
    Append(directory, company, MAX_PATH);
  }
  Append(directory, L"\\", MAX_PATH);
  Append(directory, product, MAX_PATH);
  Append(directory, L"\\logs", MAX_PATH);
  const int created = SHCreateDirectoryExW(nullptr, directory, nullptr);
  if (created != ERROR_SUCCESS && created != ERROR_ALREADY_EXISTS &&
      created != ERROR_FILE_EXISTS) {
    return false;
  }
  Copy(g_directory, directory, MAX_PATH);
  return true;
}

void FailOnPurpose() {
  *g_nowhere = 1;
}

LRESULT CALLBACK CrashTestWindowProc(HWND window, UINT message, WPARAM wparam,
                                     LPARAM lparam) {
  if (message == WM_DESTROY) {
    FailOnPurpose();
  }
  return DefWindowProcW(window, message, wparam, lparam);
}

DWORD WINAPI CrashTestThread(LPVOID) {
  Sleep(g_crash_test_wait);
  if (g_crash_test_in_callback) {
    // Windows calls the window procedure from inside DestroyWindow, as it
    // did in the crash at exit of v1.4.2.
    WNDCLASSW window_class = {};
    window_class.lpfnWndProc = CrashTestWindowProc;
    window_class.hInstance = GetModuleHandleW(nullptr);
    window_class.lpszClassName = L"LPT_CRASH_TEST";
    RegisterClassW(&window_class);
    HWND window =
        CreateWindowExW(0, window_class.lpszClassName, L"", 0, 0, 0, 0, 0,
                        HWND_MESSAGE, nullptr, window_class.hInstance, nullptr);
    DestroyWindow(window);
    return 0;
  }
  FailOnPurpose();
  return 0;
}

void StartCrashTest() {
  wchar_t mode[16];
  const DWORD length = GetEnvironmentVariableW(L"LPT_CRASH_TEST", mode, 16);
  if (length == 0 || length >= 16) {
    return;
  }
  g_crash_test_in_callback = Equal(mode, L"callback");
  if (!g_crash_test_in_callback && !Equal(mode, L"thread")) {
    return;
  }
  // `LPT_CRASH_TEST_SECONDS`: up to an hour, in digits only.
  wchar_t seconds[8];
  const DWORD digits =
      GetEnvironmentVariableW(L"LPT_CRASH_TEST_SECONDS", seconds, 8);
  if (digits > 0 && digits < 8) {
    DWORD wait = 0;
    for (DWORD i = 0; i < digits; ++i) {
      if (seconds[i] < L'0' || seconds[i] > L'9') {
        wait = 0;
        break;
      }
      wait = wait * 10 + static_cast<DWORD>(seconds[i] - L'0');
    }
    if (wait > 0 && wait <= 3600) {
      g_crash_test_wait = wait * 1000;
    }
  }
  HANDLE thread = CreateThread(nullptr, 0, CrashTestThread, nullptr, 0,
                               nullptr);
  if (thread != nullptr) {
    CloseHandle(thread);
  }
}

}  // namespace

void InstallCrashReporter() {
  if (!FindDirectory()) {
    return;
  }
  HMODULE dbghelp =
      LoadLibraryExW(L"dbghelp.dll", nullptr, LOAD_LIBRARY_SEARCH_SYSTEM32);
  if (dbghelp != nullptr) {
    g_write_dump = reinterpret_cast<MiniDumpWriteDumpFunction>(
        reinterpret_cast<void*>(GetProcAddress(dbghelp, "MiniDumpWriteDump")));
  }
  g_previous_filter = SetUnhandledExceptionFilter(OnUnhandledException);
  StartCrashTest();
}

const wchar_t* LogDirectory() {
  return g_directory;
}

void LogNativeError(const char* text) {
  if (g_directory[0] == 0) {
    return;
  }
  SYSTEMTIME now;
  GetLocalTime(&now);
  wchar_t path[kPathLength];
  StartPath(path, L"lpt_", now);
  AppendWide(path, L".log");
  // With buffers of its own: the report of a crash may be being written.
  char line[512];
  const int length = snprintf(
      line, sizeof(line), "%04d-%02d-%02dT%02d:%02d:%02d.%03d [app] [ERROR] %s\n",
      now.wYear, now.wMonth, now.wDay, now.wHour, now.wMinute, now.wSecond,
      now.wMilliseconds, text);
  if (length <= 0) {
    return;
  }
  const int limit = static_cast<int>(sizeof(line)) - 1;
  WriteBytes(path, line, static_cast<DWORD>(length < limit ? length : limit));
}
