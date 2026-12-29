// Written by tools/make_project.py from index.html.
struct Theme { let key: String; let name: String; let c: [String]; let light: Bool }
enum Themes {
    static let all: [Theme] = [
        Theme(key: "midnight", name: "Midnight", c: ["#070b16", "#0f1526", "#242c41", "#f4f7ff", "#97a3bd", "#5b9dff", "#2b68d6", "#fff"], light: false),
        Theme(key: "emerald", name: "Emerald", c: ["#06100c", "#0d1a15", "#1f3029", "#f1fff8", "#8fab9f", "#2fd08a", "#2fd08a", "#04140c"], light: false),
        Theme(key: "luna", name: "Luna", c: ["#0d0b14", "#171423", "#2d2842", "#f8f5ff", "#a7a0bf", "#b79bff", "#b79bff", "#170b30"], light: false),
        Theme(key: "chrome", name: "Chrome", c: ["#0f1113", "#1a1d20", "#343a40", "#f6f9fb", "#a0a9b1", "#d3dde6", "#d3dde6", "#0d1012"], light: false),
        Theme(key: "bone", name: "Bone", c: ["#eeebe4", "#fbfaf6", "#dad5ca", "#17151a", "#655f69", "#c4173a", "#c4173a", "#fff"], light: true),
        Theme(key: "dusk", name: "Dusk", c: ["#140d13", "#1f161e", "#382c37", "#fef2fd", "#b59ab3", "#e876b0", "#e876b0", "#1c0218"], light: false),
        Theme(key: "ocean", name: "Ocean", c: ["#040d11", "#0a1a20", "#15303a", "#eefaff", "#88b5c8", "#00d4ff", "#00d4ff", "#001820"], light: false),
        Theme(key: "violet", name: "Violet", c: ["#0c0616", "#160d24", "#2a1e42", "#f0e8ff", "#9c8cc0", "#8a2be2", "#8a2be2", "#fff"], light: false),
        Theme(key: "neon", name: "Neon", c: ["#10040c", "#1c0a18", "#36162e", "#ffe8f8", "#c08eac", "#ff1493", "#ff1493", "#1a0010"], light: false),
        Theme(key: "moss", name: "Moss", c: ["#090c06", "#121808", "#262f14", "#f4fae8", "#9aa382", "#8ba84a", "#8ba84a", "#0c1200"], light: false),
        Theme(key: "slate", name: "Slate", c: ["#0c0e12", "#141820", "#282e38", "#f0f4fa", "#8e98a8", "#6a8cbc", "#6a8cbc", "#fff"], light: false),
        Theme(key: "cherry", name: "Cherry", c: ["#120608", "#1f0d11", "#3a1a21", "#fff0f2", "#c598a0", "#ff4d67", "#ff4d67", "#2a0009"], light: false),
        Theme(key: "gold", name: "Gold", c: ["#0e0b04", "#1a150a", "#332a14", "#fff9e8", "#b8a982", "#f2c14e", "#f2c14e", "#221800"], light: false),
        Theme(key: "mint", name: "Mint", c: ["#07110f", "#0f1d1a", "#213733", "#effffb", "#8fb5ac", "#7df0cf", "#7df0cf", "#05201a"], light: false),
        Theme(key: "cobalt", name: "Cobalt", c: ["#04061a", "#0c1030", "#1f2657", "#eef1ff", "#959dcb", "#6b7cff", "#3f52e8", "#fff"], light: false),
        Theme(key: "coral", name: "Coral", c: ["#140a07", "#21130e", "#3d261d", "#fff4ef", "#c4a294", "#ff8a65", "#ff8a65", "#2b0d02"], light: false),
        Theme(key: "aqua", name: "Aqua", c: ["#03100f", "#091c1b", "#143634", "#eafffd", "#85b3af", "#1fd6c6", "#1fd6c6", "#00201d"], light: false),
        Theme(key: "sand", name: "Sand", c: ["#14110c", "#201c15", "#3a3328", "#fdf7ec", "#b5a88f", "#d9b88a", "#d9b88a", "#231803"], light: false),
        Theme(key: "mono", name: "Mono", c: ["#000000", "#121212", "#2a2a2a", "#ffffff", "#a3a3a3", "#ffffff", "#ffffff", "#000"], light: false),
        Theme(key: "ice", name: "Ice", c: ["#e9f1f8", "#f9fcff", "#cddceb", "#0e1a26", "#52687c", "#0b64b8", "#0b64b8", "#fff"], light: true),
        Theme(key: "blush", name: "Blush", c: ["#f9ecef", "#fffafb", "#efd3da", "#26121a", "#7c5a66", "#b8265c", "#b8265c", "#fff"], light: true),
    ]
}
