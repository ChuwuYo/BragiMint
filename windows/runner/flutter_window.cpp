#include "flutter_window.h"

#include <ole2.h>
#include <shellapi.h>

#include <atomic>
#include <optional>
#include <string>
#include <vector>

#include "flutter/generated_plugin_registrant.h"
#include "utils.h"

namespace {

bool HasFileDropFormat(IDataObject* data_object) {
  if (!data_object) return false;
  FORMATETC fmt{CF_HDROP, nullptr, DVASPECT_CONTENT, -1, TYMED_HGLOBAL};
  return data_object->QueryGetData(&fmt) == S_OK;
}

DWORD ResolveDropEffect(DWORD allowed_effects) {
  if (allowed_effects & DROPEFFECT_COPY) return DROPEFFECT_COPY;
  if (allowed_effects & DROPEFFECT_LINK) return DROPEFFECT_LINK;
  if (allowed_effects & DROPEFFECT_MOVE) return DROPEFFECT_MOVE;
  return DROPEFFECT_NONE;
}

flutter::EncodableList ExtractDropPaths(HDROP hdrop) {
  const UINT count = DragQueryFileW(hdrop, 0xFFFFFFFF, nullptr, 0);
  flutter::EncodableList paths;
  paths.reserve(count);
  for (UINT i = 0; i < count; ++i) {
    const UINT length = DragQueryFileW(hdrop, i, nullptr, 0);
    if (length == 0) continue;
    std::wstring buffer(length + 1, L'\0');
    const UINT copied = DragQueryFileW(hdrop, i, buffer.data(), length + 1);
    if (copied > 0) {
      buffer.resize(copied);
      const std::string utf8 = Utf8FromUtf16(buffer.c_str());
      if (!utf8.empty()) {
        paths.push_back(flutter::EncodableValue(utf8));
      }
    }
  }
  return paths;
}

}  // namespace

class FileDropTarget final : public IDropTarget {
 public:
  explicit FileDropTarget(
      flutter::MethodChannel<flutter::EncodableValue>* channel)
      : channel_(channel) {}

  void Detach() {
    channel_ = nullptr;
    accepting_ = false;
    is_dragging_ = false;
  }

  // IUnknown:
  IFACEMETHODIMP QueryInterface(REFIID riid, void** ppv) override {
    if (!ppv) return E_POINTER;
    if (riid == IID_IUnknown || riid == IID_IDropTarget) {
      *ppv = static_cast<IDropTarget*>(this);
      AddRef();
      return S_OK;
    }
    *ppv = nullptr;
    return E_NOINTERFACE;
  }

  IFACEMETHODIMP_(ULONG) AddRef() override { return ++ref_count_; }

  IFACEMETHODIMP_(ULONG) Release() override {
    const ULONG count = --ref_count_;
    if (count == 0) {
      delete this;
    }
    return count;
  }

  // IDropTarget:
  IFACEMETHODIMP DragEnter(IDataObject* data_object, DWORD grf_key_state,
                           POINTL pt, DWORD* effect) override {
    if (!effect) return E_INVALIDARG;
    const DWORD resolved =
        HasFileDropFormat(data_object) ? ResolveDropEffect(*effect)
                                       : DROPEFFECT_NONE;
    accepting_ = (resolved != DROPEFFECT_NONE);
    *effect = resolved;
    SetDragging(accepting_);
    return S_OK;
  }

  IFACEMETHODIMP DragOver(DWORD grf_key_state, POINTL pt,
                          DWORD* effect) override {
    if (!effect) return E_INVALIDARG;
    *effect = accepting_ ? ResolveDropEffect(*effect) : DROPEFFECT_NONE;
    return S_OK;
  }

  IFACEMETHODIMP DragLeave() override {
    accepting_ = false;
    SetDragging(false);
    return S_OK;
  }

  IFACEMETHODIMP Drop(IDataObject* data_object, DWORD grf_key_state, POINTL pt,
                      DWORD* effect) override {
    if (!effect) return E_INVALIDARG;
    const bool accepted = accepting_ && HasFileDropFormat(data_object);
    accepting_ = false;
    SetDragging(false);
    if (!accepted) {
      *effect = DROPEFFECT_NONE;
      return S_OK;
    }

    FORMATETC fmt{CF_HDROP, nullptr, DVASPECT_CONTENT, -1, TYMED_HGLOBAL};
    STGMEDIUM medium{};
    flutter::EncodableList paths;
    if (SUCCEEDED(data_object->GetData(&fmt, &medium))) {
      if (medium.tymed == TYMED_HGLOBAL && medium.hGlobal != nullptr) {
        paths = ExtractDropPaths(reinterpret_cast<HDROP>(medium.hGlobal));
      }
      ReleaseStgMedium(&medium);
    }

    if (!paths.empty() && channel_ != nullptr) {
      channel_->InvokeMethod(
          "onFilesDropped",
          std::make_unique<flutter::EncodableValue>(std::move(paths)));
      *effect = ResolveDropEffect(*effect);
    } else {
      *effect = DROPEFFECT_NONE;
    }
    return S_OK;
  }

 private:
  ~FileDropTarget() = default;

  void SetDragging(bool dragging) {
    if (is_dragging_ == dragging) return;
    is_dragging_ = dragging;
    if (channel_ != nullptr) {
      channel_->InvokeMethod(
          "onDragStateChanged",
          std::make_unique<flutter::EncodableValue>(dragging));
    }
  }

  std::atomic<ULONG> ref_count_{1};
  flutter::MethodChannel<flutter::EncodableValue>* channel_ = nullptr;
  bool accepting_ = false;
  bool is_dragging_ = false;
};

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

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
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  window_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "bragimint/window",
          &flutter::StandardMethodCodec::GetInstance());

  window_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        HWND hwnd = GetHandle();
        if (!hwnd) {
          result->Error("no_window", "Window handle is null");
          return;
        }

        const std::string& method = call.method_name();
        if (method == "minimize") {
          ShowWindow(hwnd, SW_MINIMIZE);
          result->Success();
          return;
        }

        if (method == "toggleMaximize") {
          ShowWindow(hwnd, IsZoomed(hwnd) ? SW_RESTORE : SW_MAXIMIZE);
          result->Success();
          return;
        }

        if (method == "close") {
          PostMessage(hwnd, WM_CLOSE, 0, 0);
          result->Success();
          return;
        }

        if (method == "startDrag") {
          ReleaseCapture();
          SendMessage(hwnd, WM_NCLBUTTONDOWN, HTCAPTION, 0);
          result->Success();
          return;
        }

        if (method == "isMaximized") {
          result->Success(flutter::EncodableValue(IsZoomed(hwnd) ? true : false));
          return;
        }

        if (method == "getHandle") {
          const int64_t handle_value = reinterpret_cast<int64_t>(hwnd);
          result->Success(flutter::EncodableValue(handle_value));
          return;
        }

        result->NotImplemented();
      });

  file_drop_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "bragimint/file_drop",
          &flutter::StandardMethodCodec::GetInstance());
  file_drop_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        if (call.method_name() != "setDropEnabled") {
          result->NotImplemented();
          return;
        }
        const auto* enabled =
            call.arguments() ? std::get_if<bool>(call.arguments()) : nullptr;
        if (!enabled) {
          result->Error("invalid_args", "Expected boolean argument");
          return;
        }
        SetDropEnabled(*enabled);
        result->Success();
      });

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::SetDropEnabled(bool enabled) {
  if (!enabled) {
    UnregisterFileDropTarget();
    return;
  }
  if (drop_target_ != nullptr) {
    return;
  }
  HWND hwnd = GetHandle();
  if (!hwnd || !file_drop_channel_) {
    return;
  }
  auto* target = new FileDropTarget(file_drop_channel_.get());
  const HRESULT hr = ::RegisterDragDrop(hwnd, target);
  if (FAILED(hr)) {
    target->Release();
    return;
  }
  drop_target_ = target;
  drop_target_hwnd_ = hwnd;
}

void FlutterWindow::UnregisterFileDropTarget() {
  if (drop_target_ == nullptr) {
    return;
  }
  drop_target_->Detach();
  if (drop_target_hwnd_ != nullptr) {
    ::RevokeDragDrop(drop_target_hwnd_);
    drop_target_hwnd_ = nullptr;
  }
  drop_target_->Release();
  drop_target_ = nullptr;
}

void FlutterWindow::OnDestroy() {
  UnregisterFileDropTarget();
  file_drop_channel_ = nullptr;
  window_channel_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  switch (message) {
    case WM_GETMINMAXINFO:
      return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
    case WM_DESTROY:
      UnregisterFileDropTarget();
      break;
    case WM_ERASEBKGND:
      return 1;
    case WM_ENTERSIZEMOVE:
      in_size_move_ = true;
      break;
    case WM_EXITSIZEMOVE:
      in_size_move_ = false;
      break;
  }

  std::optional<LRESULT> pre_base_result;
  if (message == WM_SIZE) {
    pre_base_result = Win32Window::MessageHandler(hwnd, message, wparam, lparam);
  }

  const bool should_force_redraw =
      flutter_controller_ &&
      (message == WM_SIZE || message == WM_SIZING || message == WM_MOVING ||
       message == WM_EXITSIZEMOVE || in_size_move_);

  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      if (should_force_redraw) {
        flutter_controller_->ForceRedraw();
      }
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  const LRESULT base_result =
      pre_base_result.value_or(
          Win32Window::MessageHandler(hwnd, message, wparam, lparam));

  if (should_force_redraw) {
    flutter_controller_->ForceRedraw();
  }

  return base_result;
}
