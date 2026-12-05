#include "flutter_window.h"

#include <dwmapi.h>
#include <shobjidl.h>
#include <wrl/client.h>

#include <filesystem>
#include <optional>
#include <string>
#include <vector>

#include "flutter/generated_plugin_registrant.h"

namespace {

using Microsoft::WRL::ComPtr;

std::string Utf8FromWide(const std::wstring& value) {
  if (value.empty()) return std::string();
  const int size = WideCharToMultiByte(CP_UTF8, 0, value.c_str(),
                                       static_cast<int>(value.size()),
                                       nullptr, 0, nullptr, nullptr);
  std::string result(size, '\0');
  WideCharToMultiByte(CP_UTF8, 0, value.c_str(),
                      static_cast<int>(value.size()), result.data(), size,
                      nullptr, nullptr);
  return result;
}

std::wstring WideFromUtf8(const std::string& value) {
  if (value.empty()) return std::wstring();
  const int size = MultiByteToWideChar(CP_UTF8, 0, value.c_str(),
                                       static_cast<int>(value.size()), nullptr,
                                       0);
  std::wstring result(size, L'\0');
  MultiByteToWideChar(CP_UTF8, 0, value.c_str(),
                      static_cast<int>(value.size()), result.data(), size);
  return result;
}

std::wstring SanitizeFileName(std::wstring name) {
  for (auto& character : name) {
    if (character < 32 || wcschr(L"<>:\"/\\|?*", character) != nullptr) {
      character = L'_';
    }
  }
  while (!name.empty() &&
         (name.back() == L'.' || name.back() == L' ')) {
    name.pop_back();
  }
  if (name.empty()) name = L"imported";
  return name;
}

std::wstring UniqueStagedName(const std::wstring& directory,
                              const std::wstring& raw_name) {
  const std::wstring base = SanitizeFileName(raw_name);
  std::wstring candidate = base;
  int suffix = 2;
  while (GetFileAttributesW((directory + L"\\" + candidate).c_str()) !=
         INVALID_FILE_ATTRIBUTES) {
    candidate = base + L" (" + std::to_wstring(suffix++) + L")";
  }
  return candidate;
}

bool EnsureDirectory(const std::wstring& path) {
  std::error_code error;
  std::filesystem::create_directories(std::filesystem::path(path), error);
  return std::filesystem::is_directory(std::filesystem::path(path), error);
}

enum class PickOutcome { kCanceled, kOk, kError };

// Shows the Windows shell picker. Filesystem items are returned directly;
// portable-device (MTP) items are first copied into |staging_dir| because they
// have no Win32 file path.
PickOutcome PickShellItems(HWND owner, bool folders,
                           const std::wstring& staging_dir,
                           std::vector<std::wstring>* paths, bool* staged,
                           std::wstring* error_message) {
  *staged = false;
  ComPtr<IFileOpenDialog> dialog;
  HRESULT hr =
      CoCreateInstance(CLSID_FileOpenDialog, nullptr, CLSCTX_INPROC_SERVER,
                       IID_PPV_ARGS(&dialog));
  if (FAILED(hr)) {
    *error_message = L"Unable to open the file picker.";
    return PickOutcome::kError;
  }

  DWORD options = 0;
  dialog->GetOptions(&options);
  if (folders) {
    options |= FOS_PICKFOLDERS;
  } else {
    options |= FOS_ALLOWMULTISELECT | FOS_FILEMUSTEXIST;
  }
  dialog->SetOptions(options);
  dialog->SetTitle(folders ? L"Select a folder to import"
                           : L"Select files to import");

  hr = dialog->Show(owner);
  if (hr == HRESULT_FROM_WIN32(ERROR_CANCELLED)) {
    return PickOutcome::kCanceled;
  }
  if (FAILED(hr)) {
    *error_message = L"Unable to show the file picker.";
    return PickOutcome::kError;
  }

  std::vector<ComPtr<IShellItem>> items;
  if (folders) {
    ComPtr<IShellItem> item;
    hr = dialog->GetResult(&item);
    if (FAILED(hr) || !item) {
      *error_message = L"Unable to read the selected folder.";
      return PickOutcome::kError;
    }
    items.push_back(item);
  } else {
    ComPtr<IShellItemArray> array;
    hr = dialog->GetResults(&array);
    if (FAILED(hr) || !array) {
      *error_message = L"Unable to read the selected files.";
      return PickOutcome::kError;
    }
    DWORD count = 0;
    array->GetCount(&count);
    for (DWORD index = 0; index < count; ++index) {
      ComPtr<IShellItem> item;
      if (SUCCEEDED(array->GetItemAt(index, &item)) && item) {
        items.push_back(item);
      }
    }
  }
  if (items.empty()) return PickOutcome::kCanceled;

  std::vector<ComPtr<IShellItem>> shell_items;
  std::vector<std::wstring> staged_names;
  std::vector<std::wstring> staged_paths;
  for (const auto& item : items) {
    PWSTR file_path = nullptr;
    hr = item->GetDisplayName(SIGDN_FILESYSPATH, &file_path);
    if (SUCCEEDED(hr) && file_path != nullptr && file_path[0] != L'\0') {
      paths->push_back(file_path);
      CoTaskMemFree(file_path);
      continue;
    }
    if (file_path != nullptr) CoTaskMemFree(file_path);

    PWSTR display_name = nullptr;
    item->GetDisplayName(SIGDN_NORMALDISPLAY, &display_name);
    const std::wstring name =
        display_name != nullptr ? display_name : L"imported";
    if (display_name != nullptr) CoTaskMemFree(display_name);

    const std::wstring unique_name =
        UniqueStagedName(staging_dir, name);
    shell_items.push_back(item);
    staged_names.push_back(unique_name);
    staged_paths.push_back(staging_dir + L"\\" + unique_name);
  }

  if (!shell_items.empty()) {
    if (!EnsureDirectory(staging_dir)) {
      *error_message = L"Unable to create the temporary import folder.";
      return PickOutcome::kError;
    }
    ComPtr<IFileOperation> operation;
    hr = CoCreateInstance(CLSID_FileOperation, nullptr, CLSCTX_ALL,
                          IID_PPV_ARGS(&operation));
    if (FAILED(hr)) {
      *error_message = L"Unable to start the copy operation.";
      return PickOutcome::kError;
    }
    operation->SetOperationFlags(FOF_NOCONFIRMATION | FOF_NOCONFIRMMKDIR |
                                 FOF_NOERRORUI);
    ComPtr<IShellItem> destination;
    hr = SHCreateItemFromParsingName(staging_dir.c_str(), nullptr,
                                     IID_PPV_ARGS(&destination));
    if (FAILED(hr)) {
      *error_message = L"Unable to access the temporary import folder.";
      return PickOutcome::kError;
    }
    for (size_t index = 0; index < shell_items.size(); ++index) {
      hr = operation->CopyItem(shell_items[index].Get(), destination.Get(),
                               staged_names[index].c_str(), nullptr);
      if (FAILED(hr)) {
        *error_message = L"Unable to copy the portable device item.";
        return PickOutcome::kError;
      }
    }
    hr = operation->PerformOperations();
    BOOL aborted = FALSE;
    operation->GetAnyOperationsAborted(&aborted);
    if (FAILED(hr) || aborted) {
      *error_message = L"Copying from the portable device failed or was canceled.";
      return PickOutcome::kError;
    }
    for (const auto& staged_path : staged_paths) {
      if (GetFileAttributesW(staged_path.c_str()) == INVALID_FILE_ATTRIBUTES) {
        *error_message = L"The copied item is missing after the copy.";
        return PickOutcome::kError;
      }
      paths->push_back(staged_path);
    }
    *staged = true;
  }

  return paths->empty() ? PickOutcome::kCanceled : PickOutcome::kOk;
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }
  CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());

  window_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "hide_files/window",
          &flutter::StandardMethodCodec::GetInstance());
  window_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        if (call.method_name() != "applyTheme") {
          result->NotImplemented();
          return;
        }
        bool dark = false;
        int32_t caption = 0;
        int32_t text = 0;
        if (const auto* arguments =
                std::get_if<flutter::EncodableMap>(call.arguments())) {
          const auto dark_it =
              arguments->find(flutter::EncodableValue("dark"));
          if (dark_it != arguments->end()) {
            if (const auto* value = std::get_if<bool>(&dark_it->second)) {
              dark = *value;
            }
          }
          const auto caption_it =
              arguments->find(flutter::EncodableValue("caption"));
          if (caption_it != arguments->end()) {
            if (const auto* value =
                    std::get_if<int32_t>(&caption_it->second)) {
              caption = *value;
            }
          }
          const auto text_it =
              arguments->find(flutter::EncodableValue("text"));
          if (text_it != arguments->end()) {
            if (const auto* value = std::get_if<int32_t>(&text_it->second)) {
              text = *value;
            }
          }
        }
        HWND handle = GetHandle();
        if (handle) {
          BOOL use_dark = dark ? TRUE : FALSE;
          // DWMWA_USE_IMMERSIVE_DARK_MODE.
          DwmSetWindowAttribute(handle, 20, &use_dark, sizeof(use_dark));
          if (caption != 0) {
            // DWMWA_CAPTION_COLOR (Windows 11).
            COLORREF caption_color = static_cast<COLORREF>(caption);
            DwmSetWindowAttribute(handle, 35, &caption_color,
                                  sizeof(caption_color));
          }
          if (text != 0) {
            // DWMWA_TEXT_COLOR (Windows 11).
            COLORREF text_color = static_cast<COLORREF>(text);
            DwmSetWindowAttribute(handle, 36, &text_color,
                                  sizeof(text_color));
          }
        }
        result->Success();
      });

  shell_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "hide_files/shell",
          &flutter::StandardMethodCodec::GetInstance());
  shell_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        if (call.method_name() != "pickFolder" &&
            call.method_name() != "pickFiles") {
          result->NotImplemented();
          return;
        }
        std::wstring staging_dir;
        if (const auto* arguments =
                std::get_if<flutter::EncodableMap>(call.arguments())) {
          const auto staging_it =
              arguments->find(flutter::EncodableValue("stagingDir"));
          if (staging_it != arguments->end()) {
            if (const auto* value =
                    std::get_if<std::string>(&staging_it->second)) {
              staging_dir = WideFromUtf8(*value);
            }
          }
        }
        if (staging_dir.empty()) {
          result->Error("invalid_args", "stagingDir is required");
          return;
        }
        const bool folders = call.method_name() == "pickFolder";
        std::vector<std::wstring> paths;
        bool staged = false;
        std::wstring error_message;
        const PickOutcome outcome = PickShellItems(
            GetHandle(), folders, staging_dir, &paths, &staged,
            &error_message);
        if (outcome == PickOutcome::kCanceled) {
          result->Success(flutter::EncodableValue());
          return;
        }
        if (outcome == PickOutcome::kError) {
          result->Error("shell_error", Utf8FromWide(error_message));
          return;
        }
        flutter::EncodableMap response;
        response[flutter::EncodableValue("staged")] =
            flutter::EncodableValue(staged);
        if (folders) {
          response[flutter::EncodableValue("path")] =
              flutter::EncodableValue(Utf8FromWide(paths.front()));
        } else {
          flutter::EncodableList list;
          for (const auto& path : paths) {
            list.push_back(flutter::EncodableValue(Utf8FromWide(path)));
          }
          response[flutter::EncodableValue("paths")] =
              flutter::EncodableValue(list);
        }
        result->Success(flutter::EncodableValue(response));
      });

  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
