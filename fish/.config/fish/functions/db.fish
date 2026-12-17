function db -d "Open the database client in a kitty window with a title bar colored by environment"
    # niri draws no titlebars, so kitty's tab bar acts as one. The client sets
    # the title to rainfrog(<connection>); the template picks the color from it
    # on every redraw, so the bar follows a connection switch like the niri
    # border does. The label pads itself to the tab's maximum length, which with
    # one tab is the whole bar. Keep the colors in step with the rainfrog rules in niri's config.kdl.
    set -l color "{fmt.bg._e78284 + fmt.fg._303446 if title.startswith('rainfrog(prod-') else fmt.bg._a6d189 + fmt.fg._303446 if title.startswith('rainfrog(dev-') else ''}"
    set -l bar \
        -o tab_bar_min_tabs=1 -o tab_bar_edge=top -o tab_bar_style=separator \
        -o tab_separator='' -o "tab_title_template=$color{(' ' + title):<{max_title_length}}" \
        -o active_tab_background='#51576d' -o active_tab_foreground='#c6d0f5' \
        -o active_tab_font_style=bold

    kitty --detach --class db $bar rainfrog $argv
end
