#include "capture.h"

#include <objidl.h>
#include <wincodec.h>
#include <wrl/client.h>

#include <algorithm>
#include <chrono>
#include <cmath>
#include <vector>

#include "displays.h"

namespace entoli_cephalon {
namespace {

using Microsoft::WRL::ComPtr;

constexpr UINT_PTR kFrameTimer = 2;
constexpr float kQuality = 0.7f;

FlutterError Failed(const std::string& what) {
  return FlutterError("capture", what);
}

int64_t NowMs() {
  return std::chrono::duration_cast<std::chrono::milliseconds>(
             std::chrono::system_clock::now().time_since_epoch())
      .count();
}

// [bgra] is top-down 32-bit with [width] * 4 bytes a row.
std::optional<std::vector<uint8_t>> Jpeg(const uint8_t* bgra, int width,
                                         int height) {
  // The runner initialises COM on this thread; this only covers it not.
  const HRESULT init = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
  const bool uninit = SUCCEEDED(init);
  std::optional<std::vector<uint8_t>> out;
  [&] {
    ComPtr<IWICImagingFactory> factory;
    if (FAILED(CoCreateInstance(CLSID_WICImagingFactory, nullptr,
                                CLSCTX_INPROC_SERVER,
                                IID_PPV_ARGS(&factory)))) {
      return;
    }
    ComPtr<IStream> stream;
    if (FAILED(CreateStreamOnHGlobal(nullptr, TRUE, &stream))) return;
    ComPtr<IWICBitmapEncoder> encoder;
    if (FAILED(factory->CreateEncoder(GUID_ContainerFormatJpeg, nullptr,
                                      &encoder)) ||
        FAILED(encoder->Initialize(stream.Get(), WICBitmapEncoderNoCache))) {
      return;
    }
    ComPtr<IWICBitmapFrameEncode> frame;
    ComPtr<IPropertyBag2> properties;
    if (FAILED(encoder->CreateNewFrame(&frame, &properties))) return;
    PROPBAG2 option{};
    option.pstrName = const_cast<LPOLESTR>(L"ImageQuality");
    VARIANT value;
    VariantInit(&value);
    value.vt = VT_R4;
    value.fltVal = kQuality;
    properties->Write(1, &option, &value);
    if (FAILED(frame->Initialize(properties.Get())) ||
        FAILED(frame->SetSize(width, height))) {
      return;
    }
    // The JPEG encoder takes 24-bit BGR only.
    WICPixelFormatGUID format = GUID_WICPixelFormat24bppBGR;
    if (FAILED(frame->SetPixelFormat(&format)) ||
        format != GUID_WICPixelFormat24bppBGR) {
      return;
    }
    const UINT stride = static_cast<UINT>(width) * 3;
    std::vector<uint8_t> bgr(static_cast<size_t>(stride) * height);
    for (size_t i = 0, n = static_cast<size_t>(width) * height; i < n; ++i) {
      bgr[i * 3] = bgra[i * 4];
      bgr[i * 3 + 1] = bgra[i * 4 + 1];
      bgr[i * 3 + 2] = bgra[i * 4 + 2];
    }
    if (FAILED(frame->WritePixels(height, stride,
                                  static_cast<UINT>(bgr.size()), bgr.data())) ||
        FAILED(frame->Commit()) || FAILED(encoder->Commit())) {
      return;
    }
    HGLOBAL global = nullptr;
    if (FAILED(GetHGlobalFromStream(stream.Get(), &global))) return;
    STATSTG stat{};
    if (FAILED(stream->Stat(&stat, STATFLAG_NONAME))) return;
    const auto size = static_cast<size_t>(stat.cbSize.QuadPart);
    const void* data = GlobalLock(global);
    if (!data) return;
    const auto* bytes = static_cast<const uint8_t*>(data);
    out.emplace(bytes, bytes + size);
    GlobalUnlock(global);
  }();
  if (uninit) CoUninitialize();
  return out;
}

}  // namespace

Capture::Capture(Timers* timers, const Ghost* ghost, FrameSink frames)
    : timers_(timers), ghost_(ghost), frames_(std::move(frames)) {}

Capture::~Capture() { StopFrames(); }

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
  HDC screen = GetDC(nullptr);
  HDC memory = CreateCompatibleDC(screen);
  HBITMAP bitmap =
      CreateDIBSection(screen, &info, DIB_RGB_COLORS, &bits, nullptr, 0);
  bool copied = false;
  if (memory && bitmap) {
    HGDIOBJ original = SelectObject(memory, bitmap);
    SetStretchBltMode(memory, HALFTONE);
    SetBrushOrgEx(memory, 0, 0, nullptr);
    // CAPTUREBLT takes in layered windows; the real cursor is not drawn.
    copied = StretchBlt(memory, 0, 0, width, height, screen, bounds.left,
                        bounds.top, source_width, source_height,
                        SRCCOPY | CAPTUREBLT) != 0;
    GdiFlush();
    SelectObject(memory, original);
  }
  ReleaseDC(nullptr, screen);
  if (memory) DeleteDC(memory);
  if (!copied) {
    if (bitmap) DeleteObject(bitmap);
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
    const CursorImage cursor = DrawCursor(monitor->scale * per_pixel);
    BlendCursor(cursor, static_cast<int>(std::lround(x)),
                static_cast<int>(std::lround(y)), pixels, width, height,
                width * 4);
  }
  auto jpeg = Jpeg(pixels, width, height);
  DeleteObject(bitmap);
  if (!jpeg) return Failed("The picture could not be encoded");
  return CephalonPicture(*jpeg, width, height, ToDisplay(*monitor, id),
                         NowMs());
}

std::optional<FlutterError> Capture::StartFrames(const int64_t* display,
                                                 const int64_t* max_width,
                                                 double fps) {
  if (fps <= 0) return FlutterError("invalid", "fps must be positive");
  has_display_ = display != nullptr;
  display_ = display ? *display : 0;
  has_max_width_ = max_width != nullptr;
  max_width_ = max_width ? *max_width : 0;
  const auto interval = static_cast<UINT>(std::max(1.0, 1000.0 / fps));
  timers_->Start(kFrameTimer, interval, [this] {
    auto picture = Still(has_display_ ? &display_ : nullptr,
                         has_max_width_ ? &max_width_ : nullptr);
    // A missed frame is skipped; the next tick tries again.
    if (!picture.has_error()) frames_(picture.value());
  });
  return std::nullopt;
}

void Capture::StopFrames() { timers_->Stop(kFrameTimer); }

}  // namespace entoli_cephalon
