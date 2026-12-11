"""Pinned, direct form setters with atomic reference and control-state checks."""

from .config import PACKAGE

# DEV-1060 accepted email, url and tel inputs; trees prepared before it hold the
# text-and-search check. `upgrade_previous` turns that block into this one.
KINDS_CURRENT = """    // Single-line text fields whose value is the typed text (DEV-1060).
    // Each type keeps its own kind so a type swap invalidates the baseline.
    // Number stays out: Blink sanitizes a partial entry such as "-" to "",
    // so neither a replacement nor a per-key baseline can be checked.
    switch (input->FormControlType()) {
      case mojom::blink::FormControlType::kInputText: state.kind = 1; break;
      case mojom::blink::FormControlType::kInputSearch: state.kind = 2; break;
      case mojom::blink::FormControlType::kInputEmail: state.kind = 5; break;
      case mojom::blink::FormControlType::kInputUrl: state.kind = 6; break;
      case mojom::blink::FormControlType::kInputTelephone: state.kind = 7; break;
      default: return ArxFormBaselineStatus::kUnsupported;
    }
"""
KINDS_PREVIOUS = """    const auto type = input->FormControlType();
    if (type != mojom::blink::FormControlType::kInputText &&
        type != mojom::blink::FormControlType::kInputSearch)
      return ArxFormBaselineStatus::kUnsupported;
    state.kind = type == mojom::blink::FormControlType::kInputText ? 1 : 2;
"""


def patches():
    relative = "third_party/blink/renderer/core/exported/web_form_control_element.cc"
    includes = """#include "third_party/blink/public/web/web_form_control_element.h"
#include "third_party/blink/public/web/arx_form_actions.h"
#include "third_party/blink/public/web/web_document.h"
#include "third_party/blink/renderer/core/dom/document.h"
#include "third_party/blink/renderer/core/dom/node_traversal.h"
#include "third_party/blink/renderer/core/dom/text.h"
#include "third_party/blink/renderer/core/frame/local_frame.h"
#include "third_party/blink/renderer/core/html/forms/html_option_element.h"
#include "third_party/blink/renderer/core/html/forms/html_opt_group_element.h"
#include "third_party/blink/renderer/core/layout/layout_object.h"
#include "third_party/blink/renderer/platform/crypto.h"
"""
    return [
        (relative, '#include "third_party/blink/public/web/web_form_control_element.h"', includes),
        (relative, "void WebFormControlElement::SetValue(const WebString& value, bool send_events) {",
         (PACKAGE / "Native/inspection/form_action_helper.inc").read_text()
         + "void WebFormControlElement::SetValue(const WebString& value, bool send_events) {"),
        ("third_party/blink/public/BUILD.gn", '    "web/web_form_control_element.h",',
         '    "web/web_form_control_element.h",\n    "web/arx_form_actions.h",'),
    ]


def upgrade_previous(source):
    """Turns the helper a prepared tree holds from before DEV-1060 into this one."""
    relative, anchor, current = patches()[1]
    if current.count(KINDS_CURRENT) != 1:
        raise ValueError("Form helper upgrade contract changed")
    previous = current.replace(KINDS_CURRENT, KINDS_PREVIOUS, 1)
    path = source / relative
    if not path.is_file():
        return
    text = path.read_text()
    if text.count(previous) + text.count(current) > 1:
        raise ValueError(f"Engine overlay anchor changed: {path} (duplicate form helper)")
    if previous in text:
        path.write_text(text.replace(previous, current, 1))
