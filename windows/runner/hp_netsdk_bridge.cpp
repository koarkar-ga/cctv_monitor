#include "hp_netsdk_bridge.h"

#include <flutter/standard_method_codec.h>
#include <windowsx.h>

#include <algorithm>
#include <chrono>
#include <condition_variable>
#include <cstdio>
#include <cstring>
#include <fstream>
#include <sstream>
#include <thread>
#include <vector>

#ifndef OS_WINDOWS
#define OS_WINDOWS
#endif
#pragma warning(push)
#pragma warning(disable : 4091)
#include "HPNetSDK.h"
#pragma warning(pop)

namespace {

const wchar_t* kSlotWindowClass = L"HIK_TPP_HPNET_SLOT";
const wchar_t* kPropSlotId = L"HIK_TPP_SLOT_ID";
bool g_slot_class_registered = false;

void RegisterSlotWindowClass(WNDPROC wnd_proc) {
  if (g_slot_class_registered) return;
  WNDCLASSW wc{};
  wc.style = CS_DBLCLKS;
  wc.lpfnWndProc = wnd_proc;
  wc.hInstance = GetModuleHandleW(nullptr);
  wc.hbrBackground = static_cast<HBRUSH>(GetStockObject(BLACK_BRUSH));
  wc.lpszClassName = kSlotWindowClass;
  RegisterClassW(&wc);
  g_slot_class_registered = true;
}

std::string GetStringArg(const flutter::EncodableMap& args, const char* key,
                         const std::string& fallback = "") {
  auto it = args.find(flutter::EncodableValue(key));
  if (it != args.end()) {
    if (const auto* s = std::get_if<std::string>(&it->second)) {
      return *s;
    }
  }
  return fallback;
}

int GetIntArg(const flutter::EncodableMap& args, const char* key,
              int fallback = 0) {
  auto it = args.find(flutter::EncodableValue(key));
  if (it != args.end()) {
    if (const auto* v = std::get_if<int32_t>(&it->second)) return *v;
    if (const auto* v = std::get_if<int64_t>(&it->second))
      return static_cast<int>(*v);
  }
  return fallback;
}

double GetDoubleArg(const flutter::EncodableMap& args, const char* key,
                    double fallback = 0.0) {
  auto it = args.find(flutter::EncodableValue(key));
  if (it != args.end()) {
    if (const auto* v = std::get_if<double>(&it->second)) return *v;
    if (const auto* v = std::get_if<int32_t>(&it->second))
      return static_cast<double>(*v);
    if (const auto* v = std::get_if<int64_t>(&it->second))
      return static_cast<double>(*v);
  }
  return fallback;
}

bool GetBoolArg(const flutter::EncodableMap& args, const char* key,
                bool fallback = false) {
  auto it = args.find(flutter::EncodableValue(key));
  if (it != args.end()) {
    if (const auto* v = std::get_if<bool>(&it->second)) return *v;
  }
  return fallback;
}

struct SearchContext {
  std::mutex mtx;
  std::condition_variable cv;
  bool done = false;
  bool failed = false;
  std::string json_result;
};

void CALLBACK SearchCallback(int /*iSearchHandle*/, int iType,
                             char* const pData, int iLen, void* pUser) {
  auto* ctx = static_cast<SearchContext*>(pUser);
  if (!ctx) return;
  std::lock_guard<std::mutex> lock(ctx->mtx);
  if (iType == INS_RECORD_FILE && pData != nullptr && iLen > 0) {
    ctx->json_result.assign(pData, static_cast<size_t>(iLen));
    ctx->done = true;
    ctx->cv.notify_one();
  } else if (iType == INS_RECORD_SEARCH_FAILED) {
    ctx->failed = true;
    ctx->done = true;
    ctx->cv.notify_one();
  }
}

struct DownloadContext {
  std::mutex mtx;
  std::condition_variable cv;
  bool done = false;
  bool failed = false;
  std::atomic<int64_t>* bytes_counter = nullptr;
};

void CALLBACK DownloadDoneCallback(int /*iDownloadHandle*/, int iType,
                                   int iSubType, char* const /*pData*/,
                                   int iLen, void* pUser) {
  auto* ctx = static_cast<DownloadContext*>(pUser);
  if (!ctx) return;
  if (iLen > 0 && ctx->bytes_counter) {
    ctx->bytes_counter->fetch_add(static_cast<int64_t>(iLen));
  }
  if (iType == 1 && (iSubType == INS_DOWNLOAD_STOP || iSubType == INS_DOWNLOAD_EXCEPTION)) {
    std::lock_guard<std::mutex> lock(ctx->mtx);
    ctx->failed = (iSubType == INS_DOWNLOAD_EXCEPTION);
    ctx->done = true;
    ctx->cv.notify_one();
  }
}

void CopySafeString(char* dst, size_t dst_size, const std::string& src) {
  if (dst_size == 0) return;
  size_t n = src.size() < (dst_size - 1) ? src.size() : (dst_size - 1);
  if (n > 0) {
    std::memcpy(dst, src.data(), n);
  }
  dst[n] = '\0';
}

}  // namespace

HpNetSdkBridge::HpNetSdkBridge(flutter::BinaryMessenger* messenger,
                               HWND parent_hwnd)
    : parent_hwnd_(parent_hwnd) {
  RegisterSlotWindowClass(&HpNetSdkBridge::SlotWndProc);
  if (parent_hwnd_ && IsWindow(parent_hwnd_)) {
    // Prevent Flutter's FLUTTERVIEW from painting over child HPNetSDK video HWNDs
    LONG_PTR style = GetWindowLongPtrW(parent_hwnd_, GWL_STYLE);
    if ((style & WS_CLIPCHILDREN) == 0) {
      SetWindowLongPtrW(parent_hwnd_, GWL_STYLE, style | WS_CLIPCHILDREN);
    }
  }
  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "hik_tpp/hp_netsdk",
      &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) { HandleMethodCall(call, std::move(result)); });
}

LRESULT CALLBACK HpNetSdkBridge::SlotWndProc(HWND hwnd, UINT msg,
                                             WPARAM wparam, LPARAM lparam) {
  if (msg == WM_ERASEBKGND) {
    // Prevent GDI background erase flicker between decoded video frames
    return 1;
  }
  if (msg == WM_MOUSEWHEEL) {
    auto* self = reinterpret_cast<HpNetSdkBridge*>(
        GetWindowLongPtrW(hwnd, GWLP_USERDATA));
    int slot_id = static_cast<int>(
        reinterpret_cast<intptr_t>(GetPropW(hwnd, kPropSlotId)));
    if (self && self->channel_) {
      short wheel_delta = GET_WHEEL_DELTA_WPARAM(wparam);
      POINT pt{GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam)};
      ScreenToClient(hwnd, &pt);
      RECT rc{};
      GetClientRect(hwnd, &rc);
      double w = static_cast<double>((std::max)(1L, rc.right - rc.left));
      double h = static_cast<double>((std::max)(1L, rc.bottom - rc.top));
      double nx = (std::max)(0.0, (std::min)(1.0, static_cast<double>(pt.x) / w));
      double ny = (std::max)(0.0, (std::min)(1.0, static_cast<double>(pt.y) / h));
      flutter::EncodableMap ev;
      ev[flutter::EncodableValue("type")] = flutter::EncodableValue("slotWheelZoom");
      ev[flutter::EncodableValue("slotId")] = flutter::EncodableValue(slot_id);
      ev[flutter::EncodableValue("delta")] =
          flutter::EncodableValue(wheel_delta > 0 ? 1 : -1);
      ev[flutter::EncodableValue("nx")] = flutter::EncodableValue(nx);
      ev[flutter::EncodableValue("ny")] = flutter::EncodableValue(ny);
      self->channel_->InvokeMethod("onNativeEvent",
                                   std::make_unique<flutter::EncodableValue>(ev));
    }
    return 0;
  }
  if (msg == WM_LBUTTONDOWN || msg == WM_LBUTTONDBLCLK) {
    auto* self = reinterpret_cast<HpNetSdkBridge*>(
        GetWindowLongPtrW(hwnd, GWLP_USERDATA));
    int slot_id = static_cast<int>(
        reinterpret_cast<intptr_t>(GetPropW(hwnd, kPropSlotId)));
    if (self) {
      self->EmitSlotEvent(
          msg == WM_LBUTTONDBLCLK ? "slotDoubleClick" : "slotClick", slot_id);
    }
    return 0;
  }
  return DefWindowProcW(hwnd, msg, wparam, lparam);
}

void HpNetSdkBridge::EmitSlotEvent(const std::string& type, int slot_id) {
  if (!channel_) return;
  flutter::EncodableMap ev;
  ev[flutter::EncodableValue("type")] = flutter::EncodableValue(type);
  ev[flutter::EncodableValue("slotId")] = flutter::EncodableValue(slot_id);
  channel_->InvokeMethod("onNativeEvent",
                         std::make_unique<flutter::EncodableValue>(ev));
}

void HpNetSdkBridge::ApplySlotWindow(int slot_id, bool is_playing) {
  HWND child = nullptr;
  SlotRect target{};
  bool has_bounds = false;
  bool unchanged = false;
  {
    std::lock_guard<std::mutex> lock(mutex_);
    auto hit = slot_hwnds_.find(slot_id);
    if (hit == slot_hwnds_.end() || !IsWindow(hit->second)) return;
    child = hit->second;
    auto bit = slot_bounds_.find(slot_id);
    if (bit != slot_bounds_.end()) {
      target = bit->second;
      has_bounds = true;
    }
    const bool should_show =
        has_bounds && target.visible && is_playing && target.w > 0 && target.h > 0;
    const int rw = should_show ? target.w : (target.w > 0 ? target.w : 1);
    const int rh = should_show ? target.h : (target.h > 0 ? target.h : 1);
    const bool was_visible = IsWindowVisible(child) != FALSE;
    auto ait = slot_applied_.find(slot_id);
    if (ait != slot_applied_.end() &&
        ait->second.x == target.x &&
        ait->second.y == target.y &&
        ait->second.w == rw &&
        ait->second.h == rh &&
        ait->second.visible == should_show &&
        was_visible == should_show) {
      unchanged = true;
    } else {
      slot_applied_[slot_id] = SlotRect{target.x, target.y, rw, rh, should_show};
    }
    if (!unchanged) {
      if (should_show) {
        UINT flags = SWP_NOACTIVATE | (was_visible ? SWP_NOZORDER : SWP_SHOWWINDOW);
        SetWindowPos(child, HWND_TOP, target.x, target.y, rw, rh, flags);
      } else if (was_visible) {
        SetWindowPos(child, HWND_TOP, target.x, target.y, rw, rh,
                     SWP_NOACTIVATE | SWP_NOZORDER | SWP_HIDEWINDOW);
      }
    }
  }
}

HpNetSdkBridge::~HpNetSdkBridge() {
  StopAllSlots();
  {
    std::lock_guard<std::mutex> lock(mutex_);
    for (auto& kv : slot_hwnds_) {
      if (kv.second && IsWindow(kv.second)) {
        DestroyWindow(kv.second);
      }
    }
    slot_hwnds_.clear();
  }
  if (sdk_initialized_) {
    HPNet_Fini();
    sdk_initialized_ = false;
  }
}

HWND HpNetSdkBridge::EnsureSlotWindow(int slot_id) {
  std::lock_guard<std::mutex> lock(mutex_);
  auto it = slot_hwnds_.find(slot_id);
  if (it != slot_hwnds_.end() && IsWindow(it->second)) {
    return it->second;
  }
  HWND child = CreateWindowExW(
      0, kSlotWindowClass, L"", WS_CHILD | WS_CLIPSIBLINGS, 0, 0, 1, 1,
      parent_hwnd_, nullptr, GetModuleHandleW(nullptr), nullptr);
  if (child) {
    SetWindowLongPtrW(child, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(this));
    SetPropW(child, kPropSlotId,
             reinterpret_cast<HANDLE>(static_cast<intptr_t>(slot_id)));
  }
  slot_hwnds_[slot_id] = child;
  return child;
}

void HpNetSdkBridge::StopLiveSlot(int slot_id) {
  int handle = -1;
  HWND hwnd = nullptr;
  {
    std::lock_guard<std::mutex> lock(mutex_);
    auto it = live_handles_.find(slot_id);
    if (it != live_handles_.end()) {
      handle = it->second;
      live_handles_.erase(it);
    }
    auto hit = slot_hwnds_.find(slot_id);
    if (hit != slot_hwnds_.end()) hwnd = hit->second;
  }
  if (handle >= 0) {
    HPNet_StopRealPlay(handle);
  }
  if (hwnd && IsWindow(hwnd)) {
    ShowWindow(hwnd, SW_HIDE);
  }
  {
    std::lock_guard<std::mutex> lock(mutex_);
    slot_applied_.erase(slot_id);
  }
}

void HpNetSdkBridge::StopPlaybackSlot(int slot_id) {
  int handle = -1;
  HWND hwnd = nullptr;
  {
    std::lock_guard<std::mutex> lock(mutex_);
    auto it = playback_handles_.find(slot_id);
    if (it != playback_handles_.end()) {
      handle = it->second;
      playback_handles_.erase(it);
    }
    auto hit = slot_hwnds_.find(slot_id);
    if (hit != slot_hwnds_.end()) hwnd = hit->second;
  }
  if (handle >= 0) {
    HPNet_StopPlayBack(handle);
  }
  if (hwnd && IsWindow(hwnd)) {
    ShowWindow(hwnd, SW_HIDE);
  }
  {
    std::lock_guard<std::mutex> lock(mutex_);
    slot_applied_.erase(slot_id);
  }
}

void HpNetSdkBridge::StopAllSlots() {
  std::vector<int> live_keys;
  std::vector<int> pb_keys;
  {
    std::lock_guard<std::mutex> lock(mutex_);
    for (const auto& kv : live_handles_) live_keys.push_back(kv.first);
    for (const auto& kv : playback_handles_) pb_keys.push_back(kv.first);
  }
  for (int k : live_keys) StopLiveSlot(k);
  for (int k : pb_keys) StopPlaybackSlot(k);
}

void HpNetSdkBridge::HandleMethodCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const auto& method = call.method_name();
  flutter::EncodableMap args;
  if (call.arguments()) {
    if (const auto* m = std::get_if<flutter::EncodableMap>(call.arguments())) {
      args = *m;
    }
  }

  if (method == "init") {
    const std::string ak = GetStringArg(args, "appKey");
    const std::string sk = GetStringArg(args, "secretKey");
    const std::string domain = GetStringArg(args, "areaDomain");
    if (ak.empty() || sk.empty()) {
      result->Error("INVALID_ARGS", "appKey and secretKey are required");
      return;
    }
    if (sdk_initialized_ && (last_ak_ != ak || last_sk_ != sk)) {
      StopAllSlots();
      HPNet_Fini();
      sdk_initialized_ = false;
    }
    if (!sdk_initialized_) {
      if (!HPNet_Init(ak.c_str(), sk.c_str())) {
        result->Error(
            "INIT_FAILED",
            "HPNet_Init failed, error=" + std::to_string(HPNet_GetLastError()));
        return;
      }
      sdk_initialized_ = true;
      last_ak_ = ak;
      last_sk_ = sk;
    }
    if (!domain.empty()) {
      HPNet_PLATFORM_ADDR addr{};
      CopySafeString(addr.szAddr, sizeof(addr.szAddr), domain);
      HPNet_SetLocalConfig(HPNet_LOCAL_CFG_TYPE_PLATFORM_ADDR, &addr);
    }
    char ver[32]{};
    HPNet_GetSDKVersion(ver);
    flutter::EncodableMap out;
    out[flutter::EncodableValue("ok")] = flutter::EncodableValue(true);
    out[flutter::EncodableValue("version")] =
        flutter::EncodableValue(std::string(ver));
    result->Success(flutter::EncodableValue(out));
    return;
  }

  if (method == "getVersion") {
    char ver[32]{};
    HPNet_GetSDKVersion(ver);
    result->Success(flutter::EncodableValue(std::string(ver)));
    return;
  }

  if (method == "getRxBytes") {
    IO_COUNTERS io{};
    int64_t total_rx = 0;
    if (GetProcessIoCounters(GetCurrentProcess(), &io)) {
      total_rx = static_cast<int64_t>(io.ReadTransferCount + io.OtherTransferCount);
    }
    result->Success(flutter::EncodableValue(total_rx));
    return;
  }

  if (method == "updateSlotRect") {
    const int slot_id = GetIntArg(args, "slotId", 0);
    const int x = static_cast<int>(GetDoubleArg(args, "x", 0));
    const int y = static_cast<int>(GetDoubleArg(args, "y", 0));
    const int w = static_cast<int>(GetDoubleArg(args, "width", 0));
    const int h = static_cast<int>(GetDoubleArg(args, "height", 0));
    const bool visible = GetBoolArg(args, "visible", true);
    EnsureSlotWindow(slot_id);
    bool is_playing = false;
    {
      std::lock_guard<std::mutex> lock(mutex_);
      slot_bounds_[slot_id] = SlotRect{x, y, w, h, visible};
      is_playing = live_handles_.count(slot_id) > 0 ||
                   playback_handles_.count(slot_id) > 0;
    }
    ApplySlotWindow(slot_id, is_playing);
    result->Success(flutter::EncodableValue(true));
    return;
  }

  if (method == "hideAllSlots") {
    std::lock_guard<std::mutex> lock(mutex_);
    slot_applied_.clear();
    for (auto& kv : slot_hwnds_) {
      if (kv.second && IsWindow(kv.second)) {
        ShowWindow(kv.second, SW_HIDE);
      }
    }
    result->Success(flutter::EncodableValue(true));
    return;
  }

  if (method == "startLive") {
    const int slot_id = GetIntArg(args, "slotId", 0);
    const std::string serial = GetStringArg(args, "deviceSerial");
    const int ch = GetIntArg(args, "channelNo", 1);
    const int stream_type = GetIntArg(args, "streamType", 1);
    const std::string safe_key = GetStringArg(args, "safeKey");

    HWND child = EnsureSlotWindow(slot_id);
    if (!child) {
      result->Error("NO_HWND", "Could not create child HWND for video slot");
      return;
    }
    StopLiveSlot(slot_id);
    StopPlaybackSlot(slot_id);

    HPNet_PREVIEW_PARAM param{};
    param.hPlayWnd = child;
    param.iStreamType = (stream_type == 0) ? 0 : 1;
    param.pDataCallBack = nullptr;
    CopySafeString(param.szSafeKey, sizeof(param.szSafeKey), safe_key);

    int handle = HPNet_StartRealPlay(serial.c_str(), ch, &param, nullptr);
    if (handle < 0) {
      result->Error("REALPLAY_FAILED",
                    "HPNet_StartRealPlay failed, error=" +
                        std::to_string(HPNet_GetLastError()));
      return;
    }
    {
      std::lock_guard<std::mutex> lock(mutex_);
      live_handles_[slot_id] = handle;
      slot_applied_.erase(slot_id);
    }
    ApplySlotWindow(slot_id, true);
    result->Success(flutter::EncodableValue(true));
    return;
  }

  if (method == "stopLive") {
    StopLiveSlot(GetIntArg(args, "slotId", 0));
    result->Success(flutter::EncodableValue(true));
    return;
  }

  if (method == "searchRecordings") {
    const std::string serial = GetStringArg(args, "deviceSerial");
    const int ch = GetIntArg(args, "channelNo", 1);
    const std::string start_str = GetStringArg(args, "startTimeStr");
    const std::string stop_str = GetStringArg(args, "stopTimeStr");

    auto shared_result = std::shared_ptr<
        flutter::MethodResult<flutter::EncodableValue>>(std::move(result));
    std::thread([serial, ch, start_str, stop_str, shared_result]() {
      SearchContext ctx;
      HPNet_SEARCH_PARAM param{};
      param.iChannelNo = ch;
      param.iRecordType = 0;
      param.pCallBack = SearchCallback;
      CopySafeString(param.szStartTime, sizeof(param.szStartTime), start_str);
      CopySafeString(param.szStopTime, sizeof(param.szStopTime), stop_str);

      int h = HPNet_StartSearchFile(serial.c_str(), &param, &ctx);
      if (h < 0) {
        shared_result->Error("SEARCH_FAILED",
                             "HPNet_StartSearchFile failed, error=" +
                                 std::to_string(HPNet_GetLastError()));
        return;
      }
      {
        std::unique_lock<std::mutex> lock(ctx.mtx);
        ctx.cv.wait_for(lock, std::chrono::seconds(15),
                        [&ctx]() { return ctx.done; });
      }
      HPNet_StopSearchFile(h);
      if (ctx.failed) {
        shared_result->Error("SEARCH_FAILED", "Device returned search failure");
        return;
      }
      shared_result->Success(flutter::EncodableValue(ctx.json_result));
    }).detach();
    return;
  }

  if (method == "startPlayback") {
    const int slot_id = GetIntArg(args, "slotId", 0);
    const std::string serial = GetStringArg(args, "deviceSerial");
    const int ch = GetIntArg(args, "channelNo", 1);
    const std::string start_str = GetStringArg(args, "startTimeStr");
    const std::string stop_str = GetStringArg(args, "stopTimeStr");
    const std::string safe_key = GetStringArg(args, "safeKey");

    HWND child = EnsureSlotWindow(slot_id);
    if (!child) {
      result->Error("NO_HWND", "Could not create child HWND for playback");
      return;
    }
    StopLiveSlot(slot_id);
    StopPlaybackSlot(slot_id);

    HPNet_PLAYBACK_PARAM param{};
    param.hPlayWnd = child;
    param.iChannelNo = ch;
    param.pDataCallBack = nullptr;
    CopySafeString(param.szStartTime, sizeof(param.szStartTime), start_str);
    CopySafeString(param.szStopTime, sizeof(param.szStopTime), stop_str);
    CopySafeString(param.szSafeKey, sizeof(param.szSafeKey), safe_key);

    int handle = HPNet_StartPlayBack(serial.c_str(), &param, nullptr);
    if (handle < 0) {
      result->Error("PLAYBACK_FAILED",
                    "HPNet_StartPlayBack failed, error=" +
                        std::to_string(HPNet_GetLastError()));
      return;
    }
    {
      std::lock_guard<std::mutex> lock(mutex_);
      playback_handles_[slot_id] = handle;
      slot_applied_.erase(slot_id);
    }
    ApplySlotWindow(slot_id, true);
    result->Success(flutter::EncodableValue(true));
    return;
  }

  if (method == "stopPlayback") {
    StopPlaybackSlot(GetIntArg(args, "slotId", 0));
    result->Success(flutter::EncodableValue(true));
    return;
  }

  if (method == "pausePlayback") {
    int slot_id = GetIntArg(args, "slotId", 0);
    std::lock_guard<std::mutex> lock(mutex_);
    auto it = playback_handles_.find(slot_id);
    bool ok = (it != playback_handles_.end()) && HPNet_PlayBackPause(it->second);
    result->Success(flutter::EncodableValue(ok));
    return;
  }

  if (method == "resumePlayback") {
    int slot_id = GetIntArg(args, "slotId", 0);
    std::lock_guard<std::mutex> lock(mutex_);
    auto it = playback_handles_.find(slot_id);
    bool ok =
        (it != playback_handles_.end()) && HPNet_PlayBackResume(it->second);
    result->Success(flutter::EncodableValue(ok));
    return;
  }

  if (method == "setPlaybackSpeed") {
    int slot_id = GetIntArg(args, "slotId", 0);
    int speed = GetIntArg(args, "speed", 1);
    int scale = 1;
    if (speed == 2) scale = 2;
    else if (speed == -2) scale = 3;
    else if (speed == 4) scale = 4;
    else if (speed == -4) scale = 5;
    else if (speed == 8) scale = 6;
    else if (speed == -8) scale = 7;
    std::lock_guard<std::mutex> lock(mutex_);
    auto it = playback_handles_.find(slot_id);
    bool ok = (it != playback_handles_.end()) &&
              HPNet_SetPlayBackScale(it->second, scale);
    result->Success(flutter::EncodableValue(ok));
    return;
  }

  if (method == "openSound") {
    int slot_id = GetIntArg(args, "slotId", 0);
    std::lock_guard<std::mutex> lock(mutex_);
    bool ok = false;
    auto lit = live_handles_.find(slot_id);
    if (lit != live_handles_.end()) {
      ok = HPNet_OpenPlaySound(lit->second);
    } else {
      auto pit = playback_handles_.find(slot_id);
      if (pit != playback_handles_.end()) {
        ok = HPNet_OpenPlayBackSound(pit->second);
      }
    }
    result->Success(flutter::EncodableValue(ok));
    return;
  }

  if (method == "closeSound") {
    int slot_id = GetIntArg(args, "slotId", 0);
    std::lock_guard<std::mutex> lock(mutex_);
    bool ok = false;
    auto lit = live_handles_.find(slot_id);
    if (lit != live_handles_.end()) {
      ok = HPNet_ClosePlaySound(lit->second);
    } else {
      auto pit = playback_handles_.find(slot_id);
      if (pit != playback_handles_.end()) {
        ok = HPNet_ClosePlayBackSound(pit->second);
      }
    }
    result->Success(flutter::EncodableValue(ok));
    return;
  }

  if (method == "capture") {
    int slot_id = GetIntArg(args, "slotId", 0);
    void* buf = nullptr;
    int len = 0;
    bool ok = false;
    {
      std::lock_guard<std::mutex> lock(mutex_);
      auto lit = live_handles_.find(slot_id);
      if (lit != live_handles_.end()) {
        ok = HPNet_RealPlayManualSnap(lit->second, HPNet_JPEG, &buf, &len);
      } else {
        auto pit = playback_handles_.find(slot_id);
        if (pit != playback_handles_.end()) {
          ok = HPNet_PlayBackManualSnap(pit->second, HPNet_JPEG, &buf, &len);
        }
      }
    }
    if (!ok || !buf || len <= 0) {
      if (buf) HPNet_FreeBuf(buf);
      result->Success(flutter::EncodableValue());
      return;
    }
    char temp_dir[MAX_PATH]{};
    GetTempPathA(MAX_PATH, temp_dir);
    auto ts = std::chrono::duration_cast<std::chrono::milliseconds>(
                  std::chrono::system_clock::now().time_since_epoch())
                  .count();
    std::string path = std::string(temp_dir) + "hik_snap_" +
                       std::to_string(slot_id) + "_" + std::to_string(ts) +
                       ".jpg";
    std::ofstream ofs(path, std::ios::binary);
    ofs.write(static_cast<const char*>(buf), len);
    ofs.close();
    HPNet_FreeBuf(buf);
    result->Success(flutter::EncodableValue(path));
    return;
  }

  if (method == "zoomPlayback") {
    const int slot_id = GetIntArg(args, "slotId", 100);
    const double factor = GetDoubleArg(args, "factor", 1.0);
    const double cx = (std::max)(0.0, (std::min)(1.0, GetDoubleArg(args, "cx", 0.5)));
    const double cy = (std::max)(0.0, (std::min)(1.0, GetDoubleArg(args, "cy", 0.5)));
    int handle = -1;
    {
      std::lock_guard<std::mutex> lock(mutex_);
      auto it = playback_handles_.find(slot_id);
      if (it != playback_handles_.end()) handle = it->second;
    }
    if (handle < 0) {
      result->Success(flutter::EncodableValue(false));
      return;
    }
    if (factor <= 1.0) {
      HPNet_RECT rect{};
      bool ok = HPNet_PlayBackZoomIn(handle, 0, nullptr, &rect, false);
      result->Success(flutter::EncodableValue(ok));
      return;
    }
    LONG w = 0, h = 0;
    if (!HPNet_GetPlayBackPictureSize(handle, &w, &h) || w <= 0 || h <= 0) {
      w = 1920;
      h = 1080;
    }
    const double sub_w = static_cast<double>(w) / factor;
    const double sub_h = static_cast<double>(h) / factor;
    double left = (cx * static_cast<double>(w)) - (sub_w / 2.0);
    double top = (cy * static_cast<double>(h)) - (sub_h / 2.0);
    left = (std::max)(0.0, (std::min)(static_cast<double>(w) - sub_w, left));
    top = (std::max)(0.0, (std::min)(static_cast<double>(h) - sub_h, top));
    HPNet_RECT rect{};
    rect.left = static_cast<unsigned long>(left);
    rect.top = static_cast<unsigned long>(top);
    rect.right = static_cast<unsigned long>(left + sub_w);
    rect.bottom = static_cast<unsigned long>(top + sub_h);
    bool ok = HPNet_PlayBackZoomIn(handle, 0, nullptr, &rect, true);
    result->Success(flutter::EncodableValue(ok));
    return;
  }

  if (method == "downloadClip") {
    const std::string serial = GetStringArg(args, "deviceSerial");
    const int ch = GetIntArg(args, "channelNo", 1);
    const std::string start_str = GetStringArg(args, "startTimeStr");
    const std::string stop_str = GetStringArg(args, "stopTimeStr");
    const std::string safe_key = GetStringArg(args, "safeKey");

    char user_profile[MAX_PATH]{};
    DWORD n = GetEnvironmentVariableA("USERPROFILE", user_profile, MAX_PATH);
    std::string out_dir = (n > 0 && n < MAX_PATH)
                              ? (std::string(user_profile) + "\\Downloads")
                              : ".";
    CreateDirectoryA(out_dir.c_str(), nullptr);
    auto ts = std::chrono::duration_cast<std::chrono::milliseconds>(
                  std::chrono::system_clock::now().time_since_epoch())
                  .count();
    std::string out_path = out_dir + "\\hik_clip_" + serial + "_ch" +
                           std::to_string(ch) + "_" + std::to_string(ts) +
                           ".mp4";

    {
      std::lock_guard<std::mutex> lock(download_mutex_);
      download_path_ = out_path;
      download_handle_ = -1;
    }
    download_bytes_.store(0);
    download_active_.store(true);

    auto shared_result = std::shared_ptr<
        flutter::MethodResult<flutter::EncodableValue>>(std::move(result));
    std::thread([this, serial, ch, start_str, stop_str, safe_key, out_path,
                 shared_result]() {
      DownloadContext ctx;
      ctx.bytes_counter = &download_bytes_;
      HPNet_DOWNLOAD_PARAM param{};
      param.iChannelNo = ch;
      param.pDataCallBack = DownloadDoneCallback;
      CopySafeString(param.szStartTime, sizeof(param.szStartTime), start_str);
      CopySafeString(param.szStopTime, sizeof(param.szStopTime), stop_str);
      CopySafeString(param.szSafeKey, sizeof(param.szSafeKey), safe_key);
      CopySafeString(param.szSaveFile, sizeof(param.szSaveFile), out_path);

      int h = HPNet_StartDownloadFile(serial.c_str(), &param, &ctx);
      if (h < 0) {
        download_active_.store(false);
        shared_result->Error("DOWNLOAD_FAILED",
                             "HPNet_StartDownloadFile failed, error=" +
                                 std::to_string(HPNet_GetLastError()));
        return;
      }
      {
        std::lock_guard<std::mutex> lock(download_mutex_);
        download_handle_ = h;
      }
      {
        std::unique_lock<std::mutex> lock(ctx.mtx);
        ctx.cv.wait_for(lock, std::chrono::seconds(180),
                        [&ctx]() { return ctx.done; });
      }
      HPNet_StopDownloadFile(h);
      {
        std::lock_guard<std::mutex> lock(download_mutex_);
        if (download_handle_ == h) download_handle_ = -1;
      }
      download_active_.store(false);
      if (ctx.failed) {
        shared_result->Error("DOWNLOAD_FAILED", "Download interrupted/failed");
        return;
      }
      shared_result->Success(flutter::EncodableValue(out_path));
    }).detach();
    return;
  }

  if (method == "getDownloadProgress") {
    int64_t bytes = download_bytes_.load();
    std::string path;
    {
      std::lock_guard<std::mutex> lock(download_mutex_);
      path = download_path_;
    }
    if (!path.empty()) {
      WIN32_FILE_ATTRIBUTE_DATA fad{};
      if (GetFileAttributesExA(path.c_str(), GetFileExInfoStandard, &fad)) {
        LARGE_INTEGER li{};
        li.HighPart = static_cast<LONG>(fad.nFileSizeHigh);
        li.LowPart = fad.nFileSizeLow;
        if (li.QuadPart > bytes) bytes = li.QuadPart;
      }
    }
    flutter::EncodableMap out;
    out[flutter::EncodableValue("bytes")] = flutter::EncodableValue(bytes);
    out[flutter::EncodableValue("active")] =
        flutter::EncodableValue(download_active_.load());
    result->Success(flutter::EncodableValue(out));
    return;
  }

  if (method == "stopDownload") {
    int h = -1;
    {
      std::lock_guard<std::mutex> lock(download_mutex_);
      h = download_handle_;
      download_handle_ = -1;
    }
    if (h >= 0) {
      HPNet_StopDownloadFile(h);
    }
    download_active_.store(false);
    result->Success(flutter::EncodableValue(true));
    return;
  }

  if (method == "stopAll") {
    StopAllSlots();
    result->Success(flutter::EncodableValue(true));
    return;
  }

  result->NotImplemented();
}
