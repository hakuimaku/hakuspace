#!/usr/bin/env python3
# HAKU-DESC: Provides window preview popover and hover-to-peek state controller for Classic AppBar.
# HAKU-META: {"v":1,"scope":"classic","kind":"library","domain":"shell-chrome","interface":"appbar_preview.py"}
# HAKU-TAGS: appbar, preview, wayland
"""Interactive window preview popover and hover-to-peek controller for Classic AppBar."""

POPOVER_OPEN_DELAY_MS = 220
POPOVER_CLOSE_DELAY_MS = 200
POPOVER_LEAVE_DELAY_MS = 160
PEEK_DWELL_MS = 200
POPOVER_MARGIN_GAP = 2
POPOVER_EDGE_PAD = 6
POPOVER_WIDTH = 300
POPOVER_MAX_TITLE_LEN = 48


def clamp_popover_y(anchor_y, popover_height, monitor_height, margin=POPOVER_EDGE_PAD):
    """Clamp popover top margin inside the monitor vertical bounds."""
    if monitor_height <= 0:
        return max(margin, int(anchor_y))
    max_top = max(margin, int(monitor_height) - max(0, int(popover_height)) - margin)
    return max(margin, min(int(anchor_y), max_top))


def format_window_title(title, fallback="Window", limit=POPOVER_MAX_TITLE_LEN):
    """Normalize whitespace and truncate long titles for preview card headers."""
    text = " ".join(str(title or fallback).split()) or fallback
    if len(text) > limit:
        return text[: max(1, limit - 3)] + "..."
    return text


def window_badges(win):
    """Return compact state badge strings for a compositor window snapshot."""
    badges = []
    if getattr(win, "activated", False):
        badges.append("Active")
    if getattr(win, "minimized", False):
        badges.append("Minimized")
    elif getattr(win, "fullscreen", False):
        badges.append("Fullscreen")
    elif getattr(win, "maximized", False):
        badges.append("Maximized")
    return badges


class PeekController:
    """State machine for temporary hover-to-peek focus and safe restoration."""

    def __init__(self, on_activate, enabled=True):
        self._on_activate = on_activate
        self.enabled = bool(enabled)
        self.state = "idle"
        self.origin_window = None
        self.armed_window = None
        self.peeked_window = None
        self._in_session = False
        self._origin_alive = False
        self._peeked_closed = False

    def begin_session(self, origin_window):
        """Capture the original focused window once per preview session."""
        if self._in_session and self.state != "committed":
            return
        self._in_session = True
        self.origin_window = origin_window
        self._origin_alive = origin_window is not None
        self.armed_window = None
        self.peeked_window = None
        self._peeked_closed = False
        self.state = "idle"

    def arm(self, target_window):
        """Arm a window for hover-to-peek; minimized windows are never auto-unminimized."""
        if not self.enabled or target_window is None:
            return False
        if getattr(target_window, "minimized", False):
            return False
        if self.origin_window is not None and target_window.handle_id == self.origin_window.handle_id:
            if self.state == "peeking":
                self.armed_window = target_window
                return True
            self.armed_window = None
            return False
        self.armed_window = target_window
        if self.state != "peeking":
            self.state = "armed"
        return True

    def cancel_arm(self):
        """Cancel a pending dwell without reverting an active peek."""
        self.armed_window = None
        if self.state == "armed":
            self.state = "peeking" if (self.peeked_window is not None or self._peeked_closed) else "idle"

    def fire_peek(self):
        """Focus the armed window temporarily once the dwell delay expires."""
        if not self.enabled or self.armed_window is None:
            return None
        target = self.armed_window
        self.armed_window = None
        if getattr(target, "minimized", False):
            self.state = "peeking" if (self.peeked_window is not None or self._peeked_closed) else "idle"
            return None
        if self.origin_window is not None and target.handle_id == self.origin_window.handle_id:
            self.peeked_window = None
            self._peeked_closed = False
            self.state = "idle"
            self._on_activate(self.origin_window)
            return self.origin_window
        self.peeked_window = target
        self._peeked_closed = False
        self.state = "peeking"
        self._on_activate(target)
        return target

    def commit(self, target_window):
        """Commit focus to target_window and prevent subsequent session close from reverting."""
        self.state = "committed"
        self.armed_window = None
        self.peeked_window = None
        self.origin_window = None
        self._origin_alive = False
        self._in_session = False
        self._peeked_closed = False
        if target_window is not None:
            self._on_activate(target_window)

    def revert(self, current_active_window=None):
        """Restore origin_window if still alive and focus was not moved to a third window."""
        self.armed_window = None
        should_restore = (
            self.state in ("peeking", "armed")
            and self.origin_window is not None
            and self._origin_alive
            and (self.peeked_window is not None or self._peeked_closed)
        )
        restored = False
        if should_restore:
            focus_stolen = (
                not self._peeked_closed
                and current_active_window is not None
                and self.peeked_window is not None
                and current_active_window.handle_id != self.peeked_window.handle_id
            )
            if not focus_stolen:
                self._on_activate(self.origin_window)
                restored = True
        self.peeked_window = None
        self.origin_window = None
        self._origin_alive = False
        self._in_session = False
        self._peeked_closed = False
        self.state = "idle"
        return restored

    def handle_window_closed(self, handle_id):
        """Drop references to a closed window so revert cannot target stale handles."""
        if self.origin_window is not None and self.origin_window.handle_id == handle_id:
            self.origin_window = None
            self._origin_alive = False
        if self.armed_window is not None and self.armed_window.handle_id == handle_id:
            self.armed_window = None
            if self.state == "armed":
                self.state = "peeking" if (self.peeked_window is not None or self._peeked_closed) else "idle"
        if self.peeked_window is not None and self.peeked_window.handle_id == handle_id:
            self.peeked_window = None
            self._peeked_closed = True


class AppBarPreviewPopover:
    """GTK3 LayerShell popover showing interactive window cards for an AppBar slot."""

    def __init__(
        self,
        *,
        bar_width,
        peek_controller,
        on_window_action,
        on_resolve_pixbuf,
        on_active_window,
        on_can_minimize=None,
        on_can_maximize=None,
        on_thumbnail=None,
    ):
        import gi

        gi.require_version("Gtk", "3.0")
        gi.require_version("Gdk", "3.0")
        gi.require_version("GtkLayerShell", "0.1")
        from gi.repository import Gdk, GLib, Gtk, GtkLayerShell

        self._Gdk = Gdk
        self._GLib = GLib
        self._Gtk = Gtk
        self._GtkLayerShell = GtkLayerShell

        self.bar_width = bar_width
        self.peek = peek_controller
        self._on_window_action = on_window_action
        self._on_resolve_pixbuf = on_resolve_pixbuf
        self._on_active_window = on_active_window
        self._on_can_minimize = on_can_minimize or (lambda _w: True)
        self._on_can_maximize = on_can_maximize or (lambda _w: True)
        self._on_thumbnail = on_thumbnail

        self.slot_key = None
        self._monitor = None
        self._anchor_y = POPOVER_EDGE_PAD
        self._scale = 1
        self._pointer_inside = False
        self._menu_open = False
        self._open_timer = 0
        self._close_timer = 0
        self._peek_timer = 0
        self._pending_open = None
        self._rebuilding = False

        win = Gtk.Window(type=Gtk.WindowType.TOPLEVEL)
        win.set_name("appbar-preview-popover")
        win.set_title("HakuSpace AppBar Preview")
        win.set_decorated(False)
        win.set_resizable(False)
        win.set_border_width(0)

        GtkLayerShell.init_for_window(win)
        GtkLayerShell.set_namespace(win, "hakuspace-appbar-preview")
        GtkLayerShell.set_layer(win, GtkLayerShell.Layer.OVERLAY)
        GtkLayerShell.set_keyboard_mode(win, GtkLayerShell.KeyboardMode.NONE)
        GtkLayerShell.set_anchor(win, GtkLayerShell.Edge.LEFT, True)
        GtkLayerShell.set_anchor(win, GtkLayerShell.Edge.TOP, True)
        GtkLayerShell.set_exclusive_zone(win, 0)
        GtkLayerShell.set_margin(win, GtkLayerShell.Edge.LEFT, self.bar_width + POPOVER_MARGIN_GAP)
        GtkLayerShell.set_margin(win, GtkLayerShell.Edge.TOP, POPOVER_EDGE_PAD)

        root_box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=4)
        root_box.set_name("appbar-preview-root")
        root_box.set_size_request(POPOVER_WIDTH, -1)

        header_box = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=6)
        header_box.get_style_context().add_class("appbar-preview-header")
        self._header_icon = Gtk.Image()
        self._header_label = Gtk.Label()
        self._header_label.set_xalign(0.0)
        self._header_label.set_hexpand(True)
        self._header_label.get_style_context().add_class("appbar-preview-heading")
        self._count_label = Gtk.Label()
        self._count_label.get_style_context().add_class("appbar-preview-count")
        header_box.pack_start(self._header_icon, False, False, 0)
        header_box.pack_start(self._header_label, True, True, 0)
        header_box.pack_end(self._count_label, False, False, 0)

        self._cards_box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=4)
        self._cards_box.get_style_context().add_class("appbar-preview-list")

        root_box.pack_start(header_box, False, False, 0)
        root_box.pack_start(self._cards_box, False, False, 0)
        win.add(root_box)

        win.add_events(
            Gdk.EventMask.ENTER_NOTIFY_MASK
            | Gdk.EventMask.LEAVE_NOTIFY_MASK
        )
        win.connect("enter-notify-event", self._on_popover_enter)
        win.connect("leave-notify-event", self._on_popover_leave)
        win.connect("size-allocate", self._on_size_allocate)

        self._window = win
        self._root_box = root_box
        self._visible = False

    @property
    def is_visible(self):
        return self._visible

    def schedule_open(self, slot, monitor, anchor_y, scale=1):
        """Open popover after dwell delay, or immediately when switching while already open."""
        self.cancel_close_timer()
        self._cancel_open_timer()
        if not getattr(slot, "windows", None):
            self.close(revert=True)
            return
        if self._visible:
            self.show_slot(slot, monitor, anchor_y, scale=scale)
            return
        self._pending_open = (slot, monitor, anchor_y, scale)
        self._open_timer = self._GLib.timeout_add(POPOVER_OPEN_DELAY_MS, self._fire_open)

    def _fire_open(self):
        self._open_timer = 0
        pending = self._pending_open
        self._pending_open = None
        if pending is None:
            return self._GLib.SOURCE_REMOVE
        slot, monitor, anchor_y, scale = pending
        self.show_slot(slot, monitor, anchor_y, scale=scale)
        return self._GLib.SOURCE_REMOVE

    def show_slot(self, slot, monitor, anchor_y, scale=1):
        """Display or switch the popover to the given running AppSlot."""
        if not getattr(slot, "windows", None):
            self.close(revert=True)
            return
        self.cancel_close_timer()
        self._cancel_open_timer()
        self._cancel_peek_timer()

        if not self._visible:
            self.peek.begin_session(self._on_active_window())

        self.slot_key = slot.key
        self._monitor = monitor
        self._anchor_y = int(anchor_y)
        self._scale = scale or 1
        if monitor is not None:
            self._GtkLayerShell.set_monitor(self._window, monitor)
        self._GtkLayerShell.set_margin(
            self._window, self._GtkLayerShell.Edge.LEFT, self.bar_width + POPOVER_MARGIN_GAP
        )
        self._populate(slot)
        self._apply_clamped_position()
        self._window.show_all()
        self._visible = True

    def update_slot(self, slot):
        """Refresh cards in-place for the currently open slot without disrupting hover."""
        if not self._visible:
            return
        if slot is None or not getattr(slot, "windows", None):
            self.close(revert=True)
            return
        self.slot_key = slot.key
        self._populate(slot)
        self._apply_clamped_position()
        self._window.show_all()

    def _apply_clamped_position(self):
        monitor_height = 0
        if self._monitor is not None:
            geom = self._monitor.get_geometry()
            monitor_height = geom.height
        _, nat = self._root_box.get_preferred_height()
        popover_h = max(nat, self._window.get_allocated_height())
        top = clamp_popover_y(self._anchor_y, popover_h, monitor_height)
        self._GtkLayerShell.set_margin(self._window, self._GtkLayerShell.Edge.TOP, top)

    def _on_size_allocate(self, _widget, _alloc):
        if self._visible:
            self._apply_clamped_position()

    def _populate(self, slot):
        Gtk = self._Gtk
        Gdk = self._Gdk
        self._rebuilding = True
        try:
            pb = self._on_resolve_pixbuf(slot.icon_spec, self._scale, False, None)
            if pb is not None:
                scaled = pb.scale_simple(16 * self._scale, 16 * self._scale, 2)
                if scaled is not None:
                    self._header_icon.set_from_surface(
                        Gdk.cairo_surface_create_from_pixbuf(scaled, self._scale, None)
                    )
            else:
                self._header_icon.set_from_icon_name("application-x-executable", Gtk.IconSize.MENU)

            self._header_label.set_text(slot.name)
            count = len(slot.windows)
            self._count_label.set_text(f"{count} window" if count == 1 else f"{count} windows")

            for child in self._cards_box.get_children():
                self._cards_box.remove(child)

            for win in slot.windows:
                self._cards_box.pack_start(self._build_card(slot, win), False, False, 0)
        finally:
            self._rebuilding = False

    def _build_card(self, slot, win):
        Gtk = self._Gtk
        Gdk = self._Gdk

        card = Gtk.EventBox()
        card.set_visible_window(True)
        card.get_style_context().add_class("appbar-preview-card")
        if getattr(win, "activated", False):
            card.get_style_context().add_class("is-active")
        if getattr(win, "minimized", False):
            card.get_style_context().add_class("is-minimized")
        if self.peek.peeked_window is not None and self.peek.peeked_window.handle_id == win.handle_id:
            card.get_style_context().add_class("is-peeked")

        outer = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=4)
        outer.set_border_width(6)

        row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=6)
        title_box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=2)
        title_lbl = Gtk.Label(label=format_window_title(getattr(win, "title", ""), slot.name))
        title_lbl.set_xalign(0.0)
        title_lbl.set_hexpand(True)
        title_lbl.get_style_context().add_class("appbar-preview-title")
        title_box.pack_start(title_lbl, False, False, 0)

        badges = window_badges(win)
        if badges:
            badge_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=4)
            for text in badges:
                chip = Gtk.Label(label=text)
                chip.get_style_context().add_class("appbar-preview-badge")
                if text == "Active":
                    chip.get_style_context().add_class("is-active")
                elif text == "Minimized":
                    chip.get_style_context().add_class("is-minimized")
                badge_row.pack_start(chip, False, False, 0)
            title_box.pack_start(badge_row, False, False, 0)

        close_btn = Gtk.Button(label="×")
        close_btn.set_relief(Gtk.ReliefStyle.NONE)
        close_btn.set_can_focus(False)
        close_btn.set_valign(Gtk.Align.START)
        close_btn.get_style_context().add_class("appbar-preview-close")
        close_btn.connect("clicked", lambda _w, w=win: self._close_single_window(w))

        row.pack_start(title_box, True, True, 0)
        row.pack_end(close_btn, False, False, 0)
        outer.pack_start(row, False, False, 0)

        if self._on_thumbnail is not None:
            thumb = self._on_thumbnail(win)
            if thumb is not None:
                thumb_slot = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
                thumb_slot.get_style_context().add_class("appbar-preview-thumb")
                thumb_slot.pack_start(thumb, True, True, 0)
                outer.pack_start(thumb_slot, False, False, 0)

        card.add(outer)
        card.add_events(
            Gdk.EventMask.ENTER_NOTIFY_MASK
            | Gdk.EventMask.LEAVE_NOTIFY_MASK
            | Gdk.EventMask.BUTTON_PRESS_MASK
        )
        card.connect("enter-notify-event", lambda _w, ev, w=win: self._on_card_enter(ev, w))
        card.connect("leave-notify-event", lambda _w, ev, w=win: self._on_card_leave(ev, w))
        card.connect("button-press-event", lambda wgt, ev, w=win: self._on_card_press(wgt, ev, w))
        return card

    def _on_card_enter(self, event, win):
        if event.detail == self._Gdk.NotifyType.INFERIOR:
            return False
        self.cancel_close_timer()
        self._cancel_peek_timer()
        if self.peek.arm(win):
            self._peek_timer = self._GLib.timeout_add(PEEK_DWELL_MS, self._fire_peek)
        return False

    def _on_card_leave(self, event, _win):
        if self._rebuilding or event.detail == self._Gdk.NotifyType.INFERIOR:
            return False
        self._cancel_peek_timer()
        self.peek.cancel_arm()
        return False

    def _fire_peek(self):
        self._peek_timer = 0
        self.peek.fire_peek()
        return self._GLib.SOURCE_REMOVE

    def _on_card_press(self, widget, event, win):
        if event.button == 1:
            self._cancel_peek_timer()
            self._cancel_open_timer()
            self.cancel_close_timer()
            self.peek.commit(win)
            self.close(revert=False)
            return True
        if event.button == 2:
            self._close_single_window(win)
            return True
        if event.button == 3:
            self._show_card_menu(widget, event, win)
            return True
        return False

    def _close_single_window(self, win):
        self._cancel_peek_timer()
        self.peek.handle_window_closed(win.handle_id)
        self._on_window_action("close", win)

    def _show_card_menu(self, widget, event, win):
        Gtk = self._Gtk
        Gdk = self._Gdk
        menu = Gtk.Menu()
        self._menu_open = True
        self.cancel_close_timer()

        focus_item = Gtk.MenuItem(label="Focus Window")
        focus_item.connect("activate", lambda _w, w=win: (self.peek.commit(w), self.close(revert=False)))
        menu.append(focus_item)

        if getattr(win, "minimized", False):
            restore_item = Gtk.MenuItem(label="Restore")
            restore_item.connect(
                "activate",
                lambda _w, w=win: (self.peek.commit(None), self._on_window_action("restore", w), self.close(revert=False)),
            )
            menu.append(restore_item)
        elif self._on_can_minimize(win):
            min_item = Gtk.MenuItem(label="Minimize")
            min_item.connect(
                "activate",
                lambda _w, w=win: (self.peek.commit(None), self._on_window_action("minimize", w), self.close(revert=False)),
            )
            menu.append(min_item)

        if self._on_can_maximize(win):
            is_max = bool(getattr(win, "maximized", False))
            max_item = Gtk.MenuItem(label="Unmaximize" if is_max else "Maximize")
            action = "unmaximize" if is_max else "maximize"
            max_item.connect(
                "activate",
                lambda _w, w=win, act=action: (self.peek.commit(None), self._on_window_action(act, w), self.close(revert=False)),
            )
            menu.append(max_item)

        menu.append(Gtk.SeparatorMenuItem())
        close_item = Gtk.MenuItem(label="Close Window")
        close_item.connect("activate", lambda _w, w=win: self._close_single_window(w))
        menu.append(close_item)

        def _on_deactivate(_m):
            self._menu_open = False
            if not self._pointer_inside:
                self.schedule_close(POPOVER_LEAVE_DELAY_MS)

        menu.connect("deactivate", _on_deactivate)
        menu.show_all()
        menu.popup_at_widget(widget, Gdk.Gravity.EAST, Gdk.Gravity.WEST, event)

    def _on_popover_enter(self, _widget, event):
        if event.detail == self._Gdk.NotifyType.INFERIOR:
            return False
        self._pointer_inside = True
        self.cancel_close_timer()
        return False

    def _on_popover_leave(self, _widget, event):
        if self._rebuilding or event.detail == self._Gdk.NotifyType.INFERIOR:
            return False
        self._pointer_inside = False
        if not self._menu_open:
            self.schedule_close(POPOVER_LEAVE_DELAY_MS)
        return False

    def schedule_close(self, delay_ms=POPOVER_CLOSE_DELAY_MS):
        """Close after a short grace period so pointer can cross between bar and popover."""
        self._cancel_open_timer()
        if self._menu_open or not self._visible:
            return
        self.cancel_close_timer()
        self._close_timer = self._GLib.timeout_add(int(delay_ms), self._fire_close)

    def _fire_close(self):
        self._close_timer = 0
        if not self._pointer_inside and not self._menu_open:
            self.close(revert=True)
        return self._GLib.SOURCE_REMOVE

    def cancel_close_timer(self):
        if self._close_timer:
            self._GLib.source_remove(self._close_timer)
            self._close_timer = 0

    def _cancel_open_timer(self):
        self._pending_open = None
        if self._open_timer:
            self._GLib.source_remove(self._open_timer)
            self._open_timer = 0

    def _cancel_peek_timer(self):
        if self._peek_timer:
            self._GLib.source_remove(self._peek_timer)
            self._peek_timer = 0

    def close(self, revert=True):
        """Hide popover, cancel timers, and optionally revert any active hover peek."""
        self._cancel_open_timer()
        self.cancel_close_timer()
        self._cancel_peek_timer()
        self._pointer_inside = False
        self._visible = False
        self.slot_key = None
        self._window.hide()
        if revert:
            self.peek.revert(self._on_active_window())

    def destroy(self):
        """Tear down timers and LayerShell window cleanly."""
        self.close(revert=False)
        self._window.destroy()
