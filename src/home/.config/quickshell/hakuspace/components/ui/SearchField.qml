import QtQuick
import "../../services"

TextField {
    id: root

    leadingIcon: "⌕"
    leadingIconFontFamily: Theme.fontFamily
    clearable: true
    clearOnEscape: true
    pill: true
    placeholderText: "Search…"
    accessibleName: "Search"

    function focusSearch() {
        focusInput(true)
    }
}
