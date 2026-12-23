import QtQuick
import "../../config/UiCatalog.js" as UiCatalog
import "../../services"

TextField {
    id: root

    leadingIcon: UiCatalog.icons.search
    leadingIconFontFamily: Theme.iconFontFamily
    clearable: true
    clearOnEscape: true
    pill: false
    placeholderText: "Search…"
    accessibleName: "Search"

    function focusSearch() {
        focusInput(true)
    }
}
