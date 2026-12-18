#ifndef RUNNER_DROP_CORNER_H_
#define RUNNER_DROP_CORNER_H_

#include <cstdint>
#include <functional>
#include <string>
#include <vector>

struct IDropTarget;

// The OLE target lives on the runner thread, independently of the Flutter
// window's placement, visibility and activation.
class DropCorner {
 public:
  using OnDrop = std::function<void(const std::vector<std::wstring>&)>;

  DropCorner() = default;
  ~DropCorner();
  DropCorner(const DropCorner&) = delete;
  DropCorner& operator=(const DropCorner&) = delete;

  // Borrowed until Disable or the next Enable. Null on registration failure.
  IDropTarget* Enable(const std::vector<uint8_t>& hint,
                      const std::vector<uint8_t>& panel, OnDrop on_drop);
  void Disable();

 private:
  class Target;
  Target* target_ = nullptr;
};

#endif  // RUNNER_DROP_CORNER_H_
