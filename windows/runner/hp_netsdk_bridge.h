#ifndef RUNNER_HP_NETSDK_BRIDGE_H_
#define RUNNER_HP_NETSDK_BRIDGE_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <atomic>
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
  void ApplySlotWindow(int slot_id, bool is_playing);
  void EmitSlotEvent(const std::string& type, int slot_id);
  void StopLiveSlot(int slot_id);
  void StopPlaybackSlot(int slot_id);
  void StopAllSlots();

  static LRESULT CALLBACK SlotWndProc(HWND hwnd, UINT msg, WPARAM wparam,
                                      LPARAM lparam);

  HWND parent_hwnd_ = nullptr;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  bool sdk_initialized_ = false;
  std::string last_ak_;
  std::string last_sk_;

  struct SlotRect {
    int x = 0;
    int y = 0;
    int w = 0;
    int h = 0;
    bool visible = false;
  };

  std::mutex mutex_;
  std::map<int, HWND> slot_hwnds_;
  std::map<int, SlotRect> slot_bounds_;
  std::map<int, SlotRect> slot_applied_;
  std::map<int, int> live_handles_;
  std::map<int, int> playback_handles_;

  std::mutex download_mutex_;
  std::string download_path_;
  int download_handle_ = -1;
  std::atomic<int64_t> download_bytes_{0};
  std::atomic<bool> download_active_{false};
};

#endif  // RUNNER_HP_NETSDK_BRIDGE_H_
