#ifndef RUNNER_HP_NETSDK_BRIDGE_H_
#define RUNNER_HP_NETSDK_BRIDGE_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <winsock2.h>
#include <windows.h>

#include <map>
#include <memory>
#include <mutex>
#include <string>

class HpNetSdkBridge {
 public:
  HpNetSdkBridge(flutter::BinaryMessenger* messenger, HWND parent_hwnd);
  ~HpNetSdkBridge();

 private:
  void HandleMethodCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

  HWND EnsureSlotWindow(int slot_id);
  void StopLiveSlot(int slot_id);
  void StopPlaybackSlot(int slot_id);
  void StopAllSlots();

  HWND parent_hwnd_ = nullptr;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  bool sdk_initialized_ = false;
  std::string last_ak_;
  std::string last_sk_;

  std::mutex mutex_;
  std::map<int, HWND> slot_hwnds_;
  std::map<int, int> live_handles_;
  std::map<int, int> playback_handles_;
};

#endif  // RUNNER_HP_NETSDK_BRIDGE_H_
