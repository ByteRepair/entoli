#include "capture.h"

#include <objbase.h>
#include <objidl.h>
#include <oleauto.h>

#include <algorithm>
#include <chrono>
#include <cmath>
#include <string>
#include <vector>

#include "displays.h"

namespace entoli_cephalon {
namespace {

using Microsoft::WRL::ComPtr;

constexpr UINT_PTR kFrameTimer = 2;
constexpr float kQuality = 0.7f;
constexpr double kMaxFps = 30.0;
constexpr double kMinFps = 0.1;

FlutterError Failed(const std::string& what) {
  return FlutterError("capture", what);
}

int64_t NowMs() {
  return std::chrono::duration_cast<std::chrono::milliseconds>(
             std::chrono::system_clock::now().time_since_epoch())
      .count();
}

// GDI handles hold the screen and the bitmap until the scope ends, rather
// than at each early return.
class ScreenDc {
 public:
  ScreenDc() : dc_(GetDC(nullptr)) {}
  ~ScreenDc() {
    if (dc_) ReleaseDC(nullptr, dc_);
  }
  ScreenDc(const ScreenDc&) = delete;
  ScreenDc& operator=(const ScreenDc&) = delete;
  HDC get() const { return dc_; }

 private:
  HDC dc_;
};

class MemoryDc {
 public:
  explicit MemoryDc(HDC screen) : dc_(CreateCompatibleDC(screen)) {}
  ~MemoryDc() {
    if (dc_) DeleteDC(dc_);
  }
  MemoryDc(const MemoryDc&) = delete;
  MemoryDc& operator=(const MemoryDc&) = delete;
  HDC get() const { return dc_; }

 private:
  HDC dc_;
};

class Bitmap {
 public:
  Bitmap(HDC screen, BITMAPINFO* info, void** bits)
      : bitmap_(CreateDIBSection(screen, info, DIB_RGB_COLORS, bits, nullptr, 0)) {}
  ~Bitmap() {
    if (bitmap_) DeleteObject(bitmap_);
  }
  Bitmap(const Bitmap&) = delete;
  Bitmap& operator=(const Bitmap&) = delete;
  HBITMAP get() const { return bitmap_; }

 private:
  HBITMAP bitmap_;
};

class Selection {
 public:
  Selection(HDC dc, HBITMAP bitmap)
      : dc_(dc), original_(SelectObject(dc, bitmap)) {}
  ~Selection() {
    if (valid()) SelectObject(dc_, original_);
  }
  Selection(const Selection&) = delete;
  Selection& operator=(const Selection&) = delete;
  bool valid() const {
    return original_ != nullptr && original_ != HGDI_ERROR;
  }

 private:
  HDC dc_;
  HGDIOBJ original_;
};

class LockedGlobal {
 public:
  explicit LockedGlobal(HGLOBAL global)
      : global_(global), data_(GlobalLock(global)) {}
  ~LockedGlobal() {
    if (data_) GlobalUnlock(global_);
  }
  LockedGlobal(const LockedGlobal&) = delete;
  LockedGlobal& operator=(const LockedGlobal&) = delete;
  const void* data() const { return data_; }

 private:
  HGLOBAL global_;
  void* data_;
};

}  // namespace

Capture::Capture(Timers* timers, const Ghost* ghost, FrameSink frames,
                 FrameErrorSink frame_error)
    : timers_(timers),
      ghost_(ghost),
      frames_(std::move(frames)),
      frame_error_(std::move(frame_error)) {}

Capture::~Capture() { StopFrames(); }

// COM is initialised by the runner on the platform thread, where this runs.
std::optional<std::vector<uint8_t>> Capture::Jpeg(const uint8_t* bgra,
                                                  int width, int height) {
  if (!wic_ && FAILED(CoCreateInstance(CLSID_WICImagingFactory, nullptr,
                                       CLSCTX_INPROC_SERVER,
                                       IID_PPV_ARGS(&wic_)))) {
    return std::nullopt;
  }
  ComPtr<IStream> stream;
  if (FAILED(CreateStreamOnHGlobal(nullptr, TRUE, &stream))) {
    return std::nullopt;
  }
  ComPtr<IWICBitmapEncoder> encoder;
  if (FAILED(wic_->CreateEncoder(GUID_ContainerFormatJpeg, nullptr,
                                 &encoder)) ||
      FAILED(encoder->Initialize(stream.Get(), WICBitmapEncoderNoCache))) {
    return std::nullopt;
  }
  ComPtr<IWICBitmapFrameEncode> frame;
  ComPtr<IPropertyBag2> properties;
  if (FAILED(encoder->CreateNewFrame(&frame, &properties))) {
    return std::nullopt;
  }
  PROPBAG2 option{};
  option.pstrName = const_cast<LPOLESTR>(L"ImageQuality");
  VARIANT value;
  VariantInit(&value);
  value.vt = VT_R4;
  value.fltVal = kQuality;
  properties->Write(1, &option, &value);
  if (FAILED(frame->Initialize(properties.Get())) ||
      FAILED(frame->SetSize(width, height))) {
    return std::nullopt;
  }
  // The JPEG encoder takes 24-bit BGR only.
  WICPixelFormatGUID format = GUID_WICPixelFormat24bppBGR;
  if (FAILED(frame->SetPixelFormat(&format)) ||
      format != GUID_WICPixelFormat24bppBGR) {
    return std::nullopt;
  }
  const UINT stride = static_cast<UINT>(width) * 3;
  std::vector<uint8_t> bgr(static_cast<size_t>(stride) * height);
  for (size_t i = 0, n = static_cast<size_t>(width) * height; i < n; ++i) {
    bgr[i * 3] = bgra[i * 4];
    bgr[i * 3 + 1] = bgra[i * 4 + 1];
    bgr[i * 3 + 2] = bgra[i * 4 + 2];
  }
  if (FAILED(frame->WritePixels(height, stride, static_cast<UINT>(bgr.size()),
                                bgr.data())) ||
      FAILED(frame->Commit()) || FAILED(encoder->Commit())) {
    return std::nullopt;
  }
  HGLOBAL global = nullptr;
  if (FAILED(GetHGlobalFromStream(stream.Get(), &global))) return std::nullopt;
  STATSTG stat{};
  if (FAILED(stream->Stat(&stat, STATFLAG_NONAME))) return std::nullopt;
  const auto size = static_cast<size_t>(stat.cbSize.QuadPart);
  const LockedGlobal locked(global);
  if (!locked.data()) return std::nullopt;
  const auto* bytes = static_cast<const uint8_t*>(locked.data());
  return std::vector<uint8_t>(bytes, bytes + size);
}

const CursorImage& Capture::CursorAt(double scale) {
  if (!cursor_ || cursor_scale_ != scale) {
    cursor_ = DrawCursor(scale);
    cursor_scale_ = scale;
  }
  return *cursor_;
}

ErrorOr<CephalonPicture> Capture::Still(const int64_t* display,
                                        const int64_t* max_width) {
  const auto monitors = Monitors();
  int64_t id = 0;
  const Monitor* monitor = MonitorById(monitors, display, &id);
  if (!monitor) return Failed("No such display");

  const RECT& bounds = monitor->bounds;
  const int source_width = bounds.right - bounds.left;
  const int source_height = bounds.bottom - bounds.top;
  int width = source_width;
  if (max_width && *max_width > 0 && *max_width < width) {
    width = static_cast<int>(*max_width);
  }
  const int height = std::max(
      1, static_cast<int>(std::lround(
             static_cast<double>(source_height) * width / source_width)));

  BITMAPINFO info{};
  info.bmiHeader.biSize = sizeof(info.bmiHeader);
  info.bmiHeader.biWidth = width;
  info.bmiHeader.biHeight = -height;  // Top-down.
  info.bmiHeader.biPlanes = 1;
  info.bmiHeader.biBitCount = 32;
  info.bmiHeader.biCompression = BI_RGB;
  void* bits = nullptr;
  const ScreenDc screen;
  if (!screen.get()) return Failed("The screen could not be read");
  const MemoryDc memory(screen.get());
  const Bitmap bitmap(screen.get(), &info, &bits);
  if (!memory.get() || !bitmap.get() || !bits) {
    return Failed("The screen could not be read");
  }
  const Selection selection(memory.get(), bitmap.get());
  if (!selection.valid()) return Failed("The screen could not be read");
  SetStretchBltMode(memory.get(), HALFTONE);
  SetBrushOrgEx(memory.get(), 0, 0, nullptr);
  // CAPTUREBLT takes in layered windows; the real cursor is not drawn.
  const bool copied = StretchBlt(memory.get(), 0, 0, width, height,
                                 screen.get(), bounds.left, bounds.top,
                                 source_width, source_height,
                                 SRCCOPY | CAPTUREBLT) != 0;
  GdiFlush();
  if (!copied) {
    // Fails on the secure desktop (UAC, the lock screen).
    return Failed("The screen could not be read");
  }

  auto* pixels = static_cast<uint8_t*>(bits);
  const double per_pixel = static_cast<double>(width) / source_width;
  if (const auto ghost = ghost_->Position()) {
    // Desktop points to this picture's pixels.
    const double x =
        (ghost->first * monitor->scale - bounds.left) * per_pixel;
    const double y = (ghost->second * monitor->scale - bounds.top) * per_pixel;
    const CursorImage& cursor = CursorAt(monitor->scale * per_pixel);
    BlendCursor(cursor, static_cast<int>(std::lround(x)),
                static_cast<int>(std::lround(y)), pixels, width, height,
                width * 4);
  }
  auto jpeg = Jpeg(pixels, width, height);
  if (!jpeg) return Failed("The picture could not be encoded");
  return CephalonPicture(*jpeg, width, height, ToDisplay(*monitor, id),
                         NowMs());
}

std::optional<FlutterError> Capture::StartFrames(const int64_t* display,
                                                 const int64_t* max_width,
                                                 double fps) {
  // A failed new start stops the old stream rather than leaving it running.
  StopFrames();
  if (!std::isfinite(fps) || fps <= 0) {
    return FlutterError("invalid", "fps must be positive");
  }
  const auto monitors = Monitors();
  int64_t id = 0;
  if (!MonitorById(monitors, display, &id)) return Failed("No such display");
  has_display_ = display != nullptr;
  display_ = display ? *display : 0;
  has_max_width_ = max_width != nullptr;
  max_width_ = max_width ? *max_width : 0;
  const double bounded = std::clamp(fps, kMinFps, kMaxFps);
  const auto interval =
      static_cast<UINT>(std::lround(std::max(1.0, 1000.0 / bounded)));
  timers_->Start(kFrameTimer, interval, [this] {
    auto picture = Still(has_display_ ? &display_ : nullptr,
                         has_max_width_ ? &max_width_ : nullptr);
    if (picture.has_error()) {
      StopFrames();
      if (frame_error_) frame_error_(picture.error());
      return;
    }
    frames_(picture.value());
  });
  return std::nullopt;
}

void Capture::StopFrames() { timers_->Stop(kFrameTimer); }

}  // namespace entoli_cephalon
