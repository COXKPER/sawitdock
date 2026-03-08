-- dock2-fixed.lua
local lgi = require("lgi")
local Gtk = lgi.require("Gtk", "3.0")
local Gdk = lgi.require("Gdk", "3.0")
local Wnck = lgi.require("Wnck", "3.0")
local GLib = lgi.GLib

Gtk.init()

-----------------------------------------
-- 1. KONFIGURASI DOCK
-----------------------------------------
local CONFIG = {
    apps = {
        "firefox.desktop",
        "org.gnome.Terminal.desktop",
        "discord.desktop",
        "nemo.desktop"
    },
    icon_size = 48,
    icon_size_hover = 64,
    spacing = 14,
    hide_delay_ms = 800
}

-----------------------------------------
-- 2. PARSER .DESKTOP (GLib.KeyFile)
-----------------------------------------
local function parse_desktop(desktop_file)
    local paths = {
        GLib.get_user_data_dir() .. "/applications/",
        "/usr/share/applications/",
        "/usr/local/share/applications/"
    }

    local keyfile = GLib.KeyFile()

    for _, path in ipairs(paths) do
        local full_path = path .. desktop_file
        if GLib.file_test(full_path, GLib.FileTest.EXISTS) then
            keyfile:load_from_file(full_path, GLib.KeyFileFlags.NONE)

            local ok, exec = pcall(function() return keyfile:get_string("Desktop Entry", "Exec") end)
            local ok2, icon = pcall(function() return keyfile:get_string("Desktop Entry", "Icon") end)
            local ok3, name = pcall(function() return keyfile:get_string("Desktop Entry", "Name") end)
            local ok4, wmclass = pcall(function() return keyfile:get_string("Desktop Entry", "StartupWMClass") end)

            if ok and exec and ok2 and icon then
                -- Hapus argumen %U %f %F %u dll
                exec = exec:gsub("%s+%%[^%s]+", "")
                return {
                    file = desktop_file,
                    name = name or desktop_file,
                    icon = icon,
                    cmd = exec,
                    wmclass = (wmclass and wmclass:lower()) or desktop_file:gsub("%.desktop$", ""):lower()
                }
            end
        end
    end
    return nil
end

local apps = {}
for _, desktop_name in ipairs(CONFIG.apps) do
    local app = parse_desktop(desktop_name)
    if app then
        table.insert(apps, app)
    else
        io.stderr:write("Peringatan: Tidak dapat menemukan " .. desktop_name .. "\n")
    end
end

-----------------------------------------
-- 3. WINDOW & TRANSPARANSI
-----------------------------------------
local win = Gtk.Window {
    decorated = false,
    resizable = false,
    skip_taskbar_hint = true,
    skip_pager_hint = true,
    type_hint = Gdk.WindowTypeHint.DOCK
}
win:set_keep_above(true)

local screen = win:get_screen()
local visual = screen:get_rgba_visual()
if visual then win:set_visual(visual) end

local box = Gtk.Box {
    orientation = Gtk.Orientation.HORIZONTAL,
    spacing = CONFIG.spacing,
    border_width = 10
}
win:add(box)

-----------------------------------------
-- 4. STATE & WIDGET IKON
-----------------------------------------
-- icons_map: keyed by wmclass -> { indicator = widget, image = widget, btn = widget, app = app_table }
local icons_map = {}

-- indicator_states menyimpan angka:
-- 0 = tidak jalan, 1 = running, 2 = focused (aktif)
local indicator_states = setmetatable({}, { __mode = "k" })

local function bounce_icon(img)
    -- sederhana: cepat perbesar lalu kembalikan
    local orig = CONFIG.icon_size
    local peak = math.floor(orig * 1.5)
    local steps = { peak, orig + 8, orig }
    local i = 1
    local id
    id = GLib.timeout_add(GLib.PRIORITY_DEFAULT, 50, function()
        if i > #steps then
            GLib.source_remove(id)
            return false
        end
        img:set_pixel_size(steps[i])
        i = i + 1
        return true
    end)
end

local function create_icon(app)
    local img = Gtk.Image {
        icon_name = app.icon,
        pixel_size = CONFIG.icon_size
    }

    local indicator = Gtk.DrawingArea {
        height_request = 8,
        width_request = CONFIG.icon_size
    }

    -- simpan state awal
    indicator_states[indicator] = 0

    indicator.on_draw = function(widget, cr)
        local state = indicator_states[widget] or 0
        if state > 0 then
            local w = widget:get_allocated_width()
            if state == 2 then
                -- fokus: warna hijau
                cr:set_source_rgba(0.2, 0.9, 0.2, 1.0)
            else
                -- running: warna biru
                cr:set_source_rgba(0.2, 0.6, 1.0, 1.0)
            end
            cr:arc(w / 2, 4, 4, 0, 2 * math.pi)
            cr:fill()
        end
        return true
    end

    local vbox = Gtk.Box { orientation = Gtk.Orientation.VERTICAL }
    vbox:pack_start(img, false, false, 0)
    vbox:pack_start(indicator, false, false, 2)

    local btn = Gtk.EventBox()
    btn:set_visible_window(false)
    btn:add(vbox)

    -- klik kiri: jalankan app + animasi bounce
    btn.on_button_press_event = function(widget, event)
        if event.button == 1 then
            GLib.spawn_command_line_async(app.cmd)
            bounce_icon(img)
        elseif event.button == 3 then
            -- buat menu klik kanan
            local menu = Gtk.Menu()

            local item_open = Gtk.MenuItem { label = "Buka" }
            item_open.on_activate = function()
                GLib.spawn_command_line_async(app.cmd)
                bounce_icon(img)
            end
            menu:append(item_open)

            local item_close = Gtk.MenuItem { label = "Tutup Semua" }
            item_close.on_activate = function()
                -- coba tutup window yang cocok
                local wnck_screen = Wnck.Screen.get_default()
                wnck_screen:force_update()
                for _, w in ipairs(wnck_screen:get_windows()) do
                    local cg = w:get_class_group()
                    local nm = ""
                    if cg then nm = cg:get_name():lower() end
                    if nm:find(app.wmclass, 1, true) or app.wmclass:find(nm, 1, true) then
                        pcall(function() w:close(0) end)
                    end
                end
            end
            menu:append(item_close)

            menu:show_all()
            menu:popup(nil, nil, nil, nil, event.button, event.time)
        end
        return true
    end

    btn.on_enter_notify_event = function()
        img:set_pixel_size(CONFIG.icon_size_hover)
    end

    btn.on_leave_notify_event = function()
        img:set_pixel_size(CONFIG.icon_size)
    end

    -- simpan referensi
    icons_map[app.wmclass] = {
        indicator = indicator,
        image = img,
        btn = btn,
        app = app
    }

    return btn
end

for _, a in ipairs(apps) do
    box:pack_start(create_icon(a), false, false, 0)
end

-----------------------------------------
-- 5. AUTO-CENTER & POSISI
-----------------------------------------
win.on_size_allocate = function(widget, allocation)
    local monitor = screen:get_primary_monitor()
    local geo = screen:get_monitor_geometry(monitor)
    local w = allocation.width
    local h = allocation.height

    win:move(
        geo.x + (geo.width / 2) - (w / 2),
        geo.y + geo.height - h
    )
end

win:show_all()

-----------------------------------------
-- 6. PEMANTAUAN APLIKASI WNCK (running + focused)
-----------------------------------------
local wnck_screen = Wnck.Screen.get_default()

local function update_running()
    wnck_screen:force_update()

    -- reset semua indikator
    for _, entry in pairs(icons_map) do
        indicator_states[entry.indicator] = 0
    end

    -- tandai window yg berjalan
    for _, w in ipairs(wnck_screen:get_windows()) do
        local class_group = w:get_class_group()
        local app = w:get_application()
        local match_name = ""
        if class_group then
            match_name = class_group:get_name():lower()
        elseif app then
            match_name = app:get_name():lower()
        end

        for wmclass, entry in pairs(icons_map) do
            if (match_name ~= "" and (match_name:find(wmclass, 1, true) or wmclass:find(match_name, 1, true))) then
                -- hanya set running jika belum fokus (fokus akan di-set nanti)
                if indicator_states[entry.indicator] < 1 then
                    indicator_states[entry.indicator] = 1
                end
            end
        end
    end

    -- tandai jendela yang aktif (focused)
    local active = wnck_screen:get_active_window()
    if active then
        local cg = active:get_class_group()
        local aname = ""
        if cg then aname = cg:get_name():lower() end
        for wmclass, entry in pairs(icons_map) do
            if (aname ~= "" and (aname:find(wmclass, 1, true) or wmclass:find(aname, 1, true))) then
                indicator_states[entry.indicator] = 2
            end
        end
    end

    -- redraw semua indikator
    for _, entry in pairs(icons_map) do
        entry.indicator:queue_draw()
    end

    return true
end

GLib.timeout_add(GLib.PRIORITY_DEFAULT, 1000, update_running)

-----------------------------------------
-- 7. AUTO-HIDE DOCK (edge reveal)
-----------------------------------------
local hide_timer = nil

win.on_enter_notify_event = function()
    if hide_timer then
        GLib.source_remove(hide_timer)
        hide_timer = nil
    end
end

win.on_leave_notify_event = function()
    hide_timer = GLib.timeout_add(GLib.PRIORITY_DEFAULT, CONFIG.hide_delay_ms, function()
        win:hide()
        hide_timer = nil
        return false
    end)
end

local function edge_check()
    local display = Gdk.Display.get_default()
    local seat = display:get_default_seat()
    local pointer = seat:get_pointer()
    local _, x, y = pointer:get_position()

    local monitor = screen:get_primary_monitor()
    local geo = screen:get_monitor_geometry(monitor)

    if y >= (geo.y + geo.height - 2) then
        win:show_all()
    end

    return true
end

GLib.timeout_add(GLib.PRIORITY_DEFAULT, 150, edge_check)

-----------------------------------------
-- RUN
-----------------------------------------
win.on_destroy = Gtk.main_quit
Gtk.main()
