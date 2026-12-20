#ifndef ENTOLI_CEPHALON_LINUX_SCREEN_ENCODER_H_
#define ENTOLI_CEPHALON_LINUX_SCREEN_ENCODER_H_

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

namespace entoli_cephalon {

// Turns a screenshot into a JPEG on a worker thread, with a crop and the
// ghost cursor drawn in. The channel's `encode` answer.
class ScreenEncoder {
 public:
  // The rectangle kept from the image, in fractions of it.
  struct Crop {
    double left = 0;
    double top = 0;
    double width = 1;
    double height = 1;
  };

  // The ghost cursor's tip in fractions of the crop; negative for none.
  struct Ghost {
    double x = -1;
    double y = -1;
    bool visible() const { return x >= 0 && y >= 0; }
  };

  // Starts encoding [call]'s image and answers the call once it is done.
  static void Start(FlMethodCall* call);
};

}  // namespace entoli_cephalon

#endif  // ENTOLI_CEPHALON_LINUX_SCREEN_ENCODER_H_
