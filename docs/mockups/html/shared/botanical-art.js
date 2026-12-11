/* Savia — Editorial Botanical SVG Art & Clean iOS Icons */

window.SaviaArt = (function () {
  function statusBarHTML(time = "9:41", extraClass = "") {
    return `
      <div class="status-bar ${extraClass}">
        <span class="status-time">${time}</span>
        <div class="dynamic-island"></div>
        <div class="status-icons">
          <svg width="17" height="12" viewBox="0 0 17 12" fill="none">
            <rect x="0.5" y="7.5" width="2.8" height="4" rx="1" fill="currentColor"/>
            <rect x="4.7" y="5.5" width="2.8" height="6" rx="1" fill="currentColor"/>
            <rect x="8.9" y="3" width="2.8" height="8.5" rx="1" fill="currentColor"/>
            <rect x="13.1" y="0.5" width="2.8" height="11" rx="1" fill="currentColor"/>
          </svg>
          <svg width="16" height="12" viewBox="0 0 16 12" fill="none">
            <path d="M8 9.8a1.2 1.2 0 1 1 0 2.4 1.2 1.2 0 0 1 0-2.4Z" fill="currentColor"/>
            <path d="M5.1 7.8a4.2 4.2 0 0 1 5.8 0" stroke="currentColor" stroke-width="1.5" stroke-linecap="round"/>
            <path d="M2.6 5.2a7.8 7.8 0 0 1 10.8 0" stroke="currentColor" stroke-width="1.5" stroke-linecap="round"/>
            <path d="M0.8 2.9a10.6 10.6 0 0 1 14.4 0" stroke="currentColor" stroke-width="1.5" stroke-linecap="round"/>
          </svg>
          <svg width="25" height="12" viewBox="0 0 25 12" fill="none">
            <rect x="0.75" y="1" width="20.5" height="10" rx="3" stroke="currentColor" stroke-width="1.2" opacity="0.45"/>
            <rect x="2.5" y="2.7" width="16.5" height="6.6" rx="1.6" fill="currentColor"/>
            <path d="M22.8 4.2v3.6a1.4 1.4 0 0 0 0-3.6Z" fill="currentColor" opacity="0.45"/>
          </svg>
        </div>
      </div>
    `;
  }

  const icons = {
    leaf: (fill = "none", stroke = "currentColor", size = 18) => `
      <svg width="${size}" height="${size}" viewBox="0 0 24 24" fill="none">
        <path d="M19.5 4.5C12.2 4.5 6.2 8.2 5.2 15.6c-.2 1.5.9 2.9 2.4 2.9 7.4-.2 11.9-5.8 11.9-14Z" fill="${fill}" stroke="${stroke}" stroke-width="1.75" stroke-linejoin="round"/>
        <path d="M5 19.5c2.2-3.4 5.7-6.8 10.5-10" stroke="${stroke}" stroke-width="1.75" stroke-linecap="round"/>
      </svg>`,
    chat: (fill = "none", stroke = "currentColor", size = 19) => `
      <svg width="${size}" height="${size}" viewBox="0 0 24 24" fill="none">
        <path d="M4.5 11.5a7.5 7.5 0 1 1 13.7 4.2l1.1 3.8-4-1.1a7.5 7.5 0 0 1-10.8-6.9Z" fill="${fill}" stroke="${stroke}" stroke-width="1.75" stroke-linejoin="round"/>
        <path d="M9.2 13.8c1.4-2.8 4.2-4.3 6.3-4.5-.2 2.7-1.9 5.1-4.8 5.2" stroke="${fill === 'none' ? stroke : '#FFFFFF'}" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"/>
        <path d="M9 14.3l2.9-2.5" stroke="${fill === 'none' ? stroke : '#FFFFFF'}" stroke-width="1.4" stroke-linecap="round"/>
      </svg>`,
    settings: (fill = "none", stroke = "currentColor", size = 19) => `
      <svg width="${size}" height="${size}" viewBox="0 0 24 24" fill="none">
        <circle cx="12" cy="12" r="3" fill="${fill}" stroke="${stroke}" stroke-width="1.75"/>
        <path d="M19.4 15a1.6 1.6 0 0 0 .3 1.8l.1.1a2 2 0 1 1-2.8 2.8l-.1-.1a1.6 1.6 0 0 0-1.8-.3 1.6 1.6 0 0 0-1 1.5V21a2 2 0 1 1-4 0v-.1a1.6 1.6 0 0 0-1-1.5 1.6 1.6 0 0 0-1.8.3l-.1.1a2 2 0 1 1-2.8-2.8l.1-.1a1.6 1.6 0 0 0 .3-1.8 1.6 1.6 0 0 0-1.5-1H3a2 2 0 1 1 0-4h.1a1.6 1.6 0 0 0 1.5-1 1.6 1.6 0 0 0-.3-1.8l-.1-.1a2 2 0 1 1 2.8-2.8l.1.1a1.6 1.6 0 0 0 1.8.3H9a1.6 1.6 0 0 0 1-1.5V3a2 2 0 1 1 4 0v.1a1.6 1.6 0 0 0 1 1.5 1.6 1.6 0 0 0 1.8-.3l.1-.1a2 2 0 1 1 2.8 2.8l-.1.1a1.6 1.6 0 0 0-.3 1.8V9a1.6 1.6 0 0 0 1.5 1H21a2 2 0 1 1 0 4h-.1a1.6 1.6 0 0 0-1.5 1Z" stroke="${stroke}" stroke-width="1.6" stroke-linejoin="round"/>
      </svg>`,
    drop: (fill = "none", stroke = "currentColor", size = 17) => `
      <svg width="${size}" height="${size}" viewBox="0 0 24 24" fill="none">
        <path d="M12 2.8C12 2.8 5.5 10.2 5.5 14.8a6.5 6.5 0 0 0 13 0C18.5 10.2 12 2.8 12 2.8Z" fill="${fill}" stroke="${stroke}" stroke-width="1.8" stroke-linejoin="round"/>
      </svg>`,
    camera: (size = 20) => `<svg width="${size}" height="${size}" viewBox="0 0 24 24" fill="none"><path d="M4 8.5A2.5 2.5 0 0 1 6.5 6h1.6l1.4-2h5l1.4 2h1.6A2.5 2.5 0 0 1 20 8.5v9a2.5 2.5 0 0 1-2.5 2.5h-11A2.5 2.5 0 0 1 4 17.5v-9Z" stroke="currentColor" stroke-width="1.8" stroke-linejoin="round"/><circle cx="12" cy="13" r="3.2" stroke="currentColor" stroke-width="1.8"/></svg>`,
    plus: (size = 18) => `<svg width="${size}" height="${size}" viewBox="0 0 24 24" fill="none"><path d="M12 5v14M5 12h14" stroke="currentColor" stroke-width="2" stroke-linecap="round"/></svg>`,
    close: (size = 15) => `<svg width="${size}" height="${size}" viewBox="0 0 24 24" fill="none"><path d="M6.5 6.5l11 11M17.5 6.5l-11 11" stroke="currentColor" stroke-width="2" stroke-linecap="round"/></svg>`,
    back: (size = 18) => `<svg width="${size}" height="${size}" viewBox="0 0 24 24" fill="none"><path d="M14.5 6.5L9 12l5.5 5.5" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/></svg>`,
    chevronRight: (size = 14) => `<svg width="${size}" height="${size}" viewBox="0 0 24 24" fill="none"><path d="M9.5 6.5L15 12l-5.5 5.5" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/></svg>`,
    send: (size = 16) => `<svg width="${size}" height="${size}" viewBox="0 0 24 24" fill="none"><path d="M12 19V5M6.5 10.5L12 5l5.5 5.5" stroke="currentColor" stroke-width="2.1" stroke-linecap="round" stroke-linejoin="round"/></svg>`,
    check: (size = 13) => `<svg width="${size}" height="${size}" viewBox="0 0 24 24" fill="none"><path d="M5.5 12.5l4.2 4.2 8.8-9.2" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"/></svg>`,
    bell: (size = 15) => `<svg width="${size}" height="${size}" viewBox="0 0 24 24" fill="none"><path d="M6.5 16.5h11l-1.2-2.2V10a4.3 4.3 0 1 0-8.6 0v4.3l-1.2 2.2Z" stroke="currentColor" stroke-width="1.75" stroke-linejoin="round"/><path d="M10 19a2.2 2.2 0 0 0 4 0" stroke="currentColor" stroke-width="1.75" stroke-linecap="round"/></svg>`,
    moon: (size = 15) => `<svg width="${size}" height="${size}" viewBox="0 0 24 24" fill="none"><path d="M19.5 14.5A7.5 7.5 0 0 1 9.5 4.5a7.5 7.5 0 1 0 10 10Z" stroke="currentColor" stroke-width="1.75" stroke-linejoin="round"/></svg>`,
    globe: (size = 15) => `<svg width="${size}" height="${size}" viewBox="0 0 24 24" fill="none"><circle cx="12" cy="12" r="8.5" stroke="currentColor" stroke-width="1.7"/><path d="M3.8 12h16.4M12 3.5c2.6 2.5 3.6 5.5 3.6 8.5s-1 6-3.6 8.5c-2.6-2.5-3.6-5.5-3.6-8.5s1-6 3.6-8.5Z" stroke="currentColor" stroke-width="1.6"/></svg>`,
    ruler: (size = 15) => `<svg width="${size}" height="${size}" viewBox="0 0 24 24" fill="none"><rect x="4" y="8" width="16" height="8" rx="2" stroke="currentColor" stroke-width="1.7"/><path d="M8 8v3.5M12 8v2.5M16 8v3.5" stroke="currentColor" stroke-width="1.6" stroke-linecap="round"/></svg>`,
    download: (size = 15) => `<svg width="${size}" height="${size}" viewBox="0 0 24 24" fill="none"><path d="M12 4.5v10.5M8 11.5l4 4 4-4M5 18.5h14" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"/></svg>`,
    trash: (size = 15) => `<svg width="${size}" height="${size}" viewBox="0 0 24 24" fill="none"><path d="M5 7h14M9.5 7V5.2A1.2 1.2 0 0 1 10.7 4h2.6a1.2 1.2 0 0 1 1.2 1.2V7M7.2 7l.9 11.8a1.5 1.5 0 0 0 1.5 1.4h4.8a1.5 1.5 0 0 0 1.5-1.4L16.8 7" stroke="currentColor" stroke-width="1.75" stroke-linecap="round" stroke-linejoin="round"/></svg>`,
    apple: (size = 18) => `<svg width="${size}" height="${size}" viewBox="0 0 24 24" fill="currentColor"><path d="M16.6 12.6c0-2.1 1.7-3.1 1.8-3.2-1-1.5-2.5-1.7-3.1-1.7-1.3-.1-2.6.8-3.2.8-.7 0-1.7-.8-2.8-.7-1.5 0-2.8.9-3.6 2.2-1.5 2.7-.4 6.6 1.1 8.8.7 1.1 1.6 2.3 2.7 2.2 1.1 0 1.5-.7 2.8-.7 1.3 0 1.7.7 2.8.7 1.2 0 1.9-1.1 2.7-2.2.8-1.2 1.2-2.4 1.2-2.5 0 0-2.4-.9-2.4-3.7ZM14.4 6.2c.6-.7 1-1.7.9-2.7-.9 0-1.9.6-2.5 1.3-.5.6-1 1.6-.9 2.6 1 .1 1.9-.5 2.5-1.2Z"/></svg>`,
    journal: (size = 15) => `<svg width="${size}" height="${size}" viewBox="0 0 24 24" fill="none"><path d="M5.5 4.5h11A2.5 2.5 0 0 1 19 7v12.5a.5.5 0 0 1-.5.5H7a2 2 0 0 1-2-2V5a.5.5 0 0 1 .5-.5Z" stroke="currentColor" stroke-width="1.75"/><path d="M8.5 9h7M8.5 13h5" stroke="currentColor" stroke-width="1.6" stroke-linecap="round"/></svg>`,
    search: (size = 15) => `<svg width="${size}" height="${size}" viewBox="0 0 24 24" fill="none"><circle cx="10.8" cy="10.8" r="6.3" stroke="currentColor" stroke-width="1.8"/><path d="M15.8 15.8L20 20" stroke="currentColor" stroke-width="1.9" stroke-linecap="round"/></svg>`,
    sun: (size = 13) => `<svg width="${size}" height="${size}" viewBox="0 0 24 24" fill="none"><circle cx="12" cy="12" r="4" stroke="currentColor" stroke-width="1.8"/><path d="M12 3.5v2M12 18.5v2M3.5 12h2M18.5 12h2M6 6l1.4 1.4M16.6 16.6L18 18M18 6l-1.4 1.4M7.4 16.6L6 18" stroke="currentColor" stroke-width="1.7" stroke-linecap="round"/></svg>`,
    calendar: (size = 13) => `<svg width="${size}" height="${size}" viewBox="0 0 24 24" fill="none"><rect x="4" y="5.5" width="16" height="14.5" rx="2.5" stroke="currentColor" stroke-width="1.7"/><path d="M8 3.5v3M16 3.5v3M4 10h16" stroke="currentColor" stroke-width="1.7" stroke-linecap="round"/></svg>`
  };

  function splitNavHTML(activeTab = "plants") {
    const tabs = [
      { id: "plants", label: "Plants", icon: (a) => icons.leaf(a ? "rgba(37,104,176,0.16)" : "none", "currentColor", 18), activeCls: "active" },
      { id: "chat", label: "Chat", icon: (a) => icons.chat(a ? "#3F7354" : "none", "currentColor", 19), activeCls: "active-sage" },
      { id: "settings", label: "Settings", icon: (a) => icons.settings(a ? "rgba(37,104,176,0.16)" : "none", "currentColor", 18), activeCls: "active" }
    ];
    return `
      <div class="bottom-glass-fade"></div>
      <div class="floating-nav-wrap">
        <div class="floating-tab-bar">
          ${tabs.map(t => {
            const isActive = t.id === activeTab;
            return `<div class="tab-item ${isActive ? t.activeCls : ""}">${t.icon(isActive)}<span>${t.label}</span></div>`;
          }).join("")}
        </div>
        <div class="camera-fab">
          ${icons.camera(22)}
          <span class="camera-fab-plus">+</span>
        </div>
      </div>
      <div class="home-indicator"></div>
    `;
  }

  // Warm Terracotta Sprout Mascot
  function mascotPotSVG(width = 56, height = 56) {
    return `
      <svg width="${width}" height="${height}" viewBox="0 0 88 88" fill="none">
        <defs>
          <linearGradient id="mPot" x1="22" y1="40" x2="66" y2="78" gradientUnits="userSpaceOnUse">
            <stop offset="0%" stop-color="#D97D5E"/>
            <stop offset="55%" stop-color="#C2593F"/>
            <stop offset="100%" stop-color="#9E422C"/>
          </linearGradient>
          <linearGradient id="mRim" x1="20" y1="36" x2="68" y2="45" gradientUnits="userSpaceOnUse">
            <stop offset="0%" stop-color="#E38D6E"/>
            <stop offset="100%" stop-color="#B95036"/>
          </linearGradient>
          <linearGradient id="mLeafL" x1="22" y1="16" x2="46" y2="38" gradientUnits="userSpaceOnUse">
            <stop offset="0%" stop-color="#609B6F"/>
            <stop offset="100%" stop-color="#396C4B"/>
          </linearGradient>
          <linearGradient id="mLeafR" x1="42" y1="14" x2="66" y2="36" gradientUnits="userSpaceOnUse">
            <stop offset="0%" stop-color="#4D8A5E"/>
            <stop offset="100%" stop-color="#2E5B3E"/>
          </linearGradient>
        </defs>
        <ellipse cx="44" cy="79" rx="22" ry="4.5" fill="#1C1B19" opacity="0.10"/>
        <path d="M44 40 C44 33 41 26 34 23" stroke="#396C4B" stroke-width="2.6" stroke-linecap="round"/>
        <path d="M44 40 C44 31 48 23 56 20" stroke="#2F5E40" stroke-width="2.6" stroke-linecap="round"/>
        <path d="M41 33 C28 33 21 25 23 16 C33 15 41 22 41 33 Z" fill="url(#mLeafL)"/>
        <path d="M25 18 C31 22 36 27 40 32" stroke="#8CC299" stroke-width="1.2" stroke-linecap="round" opacity="0.7"/>
        <path d="M45 31 C45 19 54 12 65 13 C66 24 57 32 45 31 Z" fill="url(#mLeafR)"/>
        <path d="M62 15 C56 20 50 25 46 30" stroke="#8CC299" stroke-width="1.2" stroke-linecap="round" opacity="0.65"/>
        <path d="M71 29 C71 29 66 34.8 66 38.2a5 5 0 0 0 10 0C76 34.8 71 29 71 29Z" fill="#2568B0"/>
        <ellipse cx="44" cy="40.5" rx="20" ry="4.5" fill="#4A392E"/>
        <path d="M24 44 L64 44 L59 73 C58.5 76 56 78 52.5 78 L35.5 78 C32 78 29.5 76 29 73 Z" fill="url(#mPot)"/>
        <path d="M28.5 47 L31.5 73" stroke="#FFFFFF" stroke-width="2.4" stroke-linecap="round" opacity="0.18"/>
        <rect x="20" y="37" width="48" height="9.5" rx="4.75" fill="url(#mRim)"/>
        <path d="M24 39.2 H64" stroke="#FFFFFF" stroke-width="1.2" stroke-linecap="round" opacity="0.28"/>
        <circle cx="37.5" cy="58" r="2.2" fill="#2B1C16"/>
        <circle cx="50.5" cy="58" r="2.2" fill="#2B1C16"/>
        <ellipse cx="33.5" cy="61" rx="2.6" ry="1.4" fill="#E8947C" opacity="0.65"/>
        <ellipse cx="54.5" cy="61" rx="2.6" ry="1.4" fill="#E8947C" opacity="0.65"/>
        <path d="M40.8 61.5 C42 63.6 46 63.6 47.2 61.5" stroke="#2B1C16" stroke-width="1.8" stroke-linecap="round"/>
      </svg>
    `;
  }

  // Sunlit Monstera Deliciosa Portrait
  function monsteraPhotoSVG(idPrefix = "mon") {
    return `
      <svg viewBox="0 0 360 250" preserveAspectRatio="xMidYMid slice" width="100%" height="100%">
        <defs>
          <linearGradient id="${idPrefix}-wall" x1="0" y1="0" x2="1" y2="1">
            <stop offset="0%" stop-color="#F2EFE8"/>
            <stop offset="60%" stop-color="#E8E3D8"/>
            <stop offset="100%" stop-color="#DDD6C7"/>
          </linearGradient>
          <linearGradient id="${idPrefix}-sun" x1="0" y1="0" x2="0.85" y2="1">
            <stop offset="0%" stop-color="#FFFDF6" stop-opacity="0.72"/>
            <stop offset="65%" stop-color="#F9F1DF" stop-opacity="0.22"/>
            <stop offset="100%" stop-color="#F9F1DF" stop-opacity="0"/>
          </linearGradient>
          <linearGradient id="${idPrefix}-table" x1="0" y1="0" x2="0" y2="1">
            <stop offset="0%" stop-color="#DFCDB8"/>
            <stop offset="100%" stop-color="#C8B093"/>
          </linearGradient>
          <linearGradient id="${idPrefix}-sofa" x1="0" y1="0" x2="1" y2="0.5">
            <stop offset="0%" stop-color="#CEC3B3"/>
            <stop offset="100%" stop-color="#B6A896"/>
          </linearGradient>
          <linearGradient id="${idPrefix}-pot" x1="0" y1="0" x2="1" y2="0.3">
            <stop offset="0%" stop-color="#D48463"/>
            <stop offset="48%" stop-color="#BC6746"/>
            <stop offset="100%" stop-color="#8F482D"/>
          </linearGradient>
          <linearGradient id="${idPrefix}-leafA" x1="0" y1="0" x2="1" y2="1">
            <stop offset="0%" stop-color="#487F52"/>
            <stop offset="100%" stop-color="#214A2C"/>
          </linearGradient>
          <linearGradient id="${idPrefix}-leafB" x1="0" y1="0" x2="0.8" y2="1">
            <stop offset="0%" stop-color="#5B9562"/>
            <stop offset="100%" stop-color="#2D6038"/>
          </linearGradient>
          <linearGradient id="${idPrefix}-leafDark" x1="0" y1="0" x2="1" y2="1">
            <stop offset="0%" stop-color="#2E5D38"/>
            <stop offset="100%" stop-color="#173820"/>
          </linearGradient>
        </defs>
        <rect width="360" height="250" fill="url(#${idPrefix}-wall)"/>
        <rect x="0" y="0" width="24" height="215" fill="#F9F8F5"/>
        <rect x="24" y="0" width="4" height="215" fill="#D9D2C4"/>
        <path d="M18 0 C32 60 28 140 36 210 L0 210 L0 0 Z" fill="#F7F5EF" opacity="0.85"/>
        <polygon points="36,0 165,0 245,210 100,210" fill="url(#${idPrefix}-sun)"/>
        <polygon points="182,0 250,0 325,210 262,210" fill="url(#${idPrefix}-sun)" opacity="0.55"/>
        <rect x="276" y="106" width="90" height="106" rx="18" fill="url(#${idPrefix}-sofa)"/>
        <rect x="272" y="132" width="42" height="80" rx="14" fill="#C4B8A7"/>
        <rect x="0" y="202" width="360" height="48" fill="url(#${idPrefix}-table)"/>
        <line x1="0" y1="202.5" x2="360" y2="202.5" stroke="#EFE6D8" stroke-width="1.5"/>
        <ellipse cx="184" cy="225" rx="58" ry="11" fill="#5D4835" opacity="0.22"/>
        <ellipse cx="204" cy="122" rx="68" ry="52" fill="#8C8375" opacity="0.14"/>
        <g stroke="#295232" stroke-linecap="round" fill="none">
          <path d="M174 166 C164 134 138 112 110 92" stroke-width="4"/>
          <path d="M176 166 C172 128 164 90 156 54" stroke-width="4.2"/>
          <path d="M180 166 C188 126 206 88 228 58" stroke-width="4.2"/>
          <path d="M182 166 C198 138 228 118 258 104" stroke-width="3.8"/>
          <path d="M178 166 C176 140 154 132 132 136" stroke-width="3.5"/>
          <path d="M181 166 C190 144 210 142 228 150" stroke-width="3.4"/>
        </g>
        <g transform="translate(152,58) rotate(-18)">
          <path d="M0 -42 C24 -38 40 -14 36 16 C32 34 14 44 0 38 C-14 44 -32 34 -36 16 C-40 -14 -24 -38 0 -42 Z" fill="url(#${idPrefix}-leafDark)"/>
          <path d="M-34 -4 L-12 -2 M-32 14 L-10 12 M34 -6 L11 -3 M31 12 L10 10" stroke="#EAE4D7" stroke-width="4.2" stroke-linecap="round"/>
          <path d="M0 -34 V32" stroke="#4D7E57" stroke-width="1.4" opacity="0.7"/>
        </g>
        <g transform="translate(230,66) rotate(24)">
          <path d="M0 -40 C24 -36 38 -12 34 15 C30 33 13 42 0 36 C-13 42 -30 33 -34 15 C-38 -12 -24 -36 0 -40 Z" fill="url(#${idPrefix}-leafDark)"/>
          <path d="M-32 -2 L-10 0 M32 -4 L10 -1 M28 14 L9 12" stroke="#EAE4D7" stroke-width="4" stroke-linecap="round"/>
          <path d="M0 -32 V30" stroke="#4D7E57" stroke-width="1.4" opacity="0.7"/>
        </g>
        <g transform="translate(106,96) rotate(-42)">
          <path d="M0 -42 C26 -38 42 -12 38 18 C34 36 15 46 0 38 C-15 46 -34 36 -38 18 C-42 -12 -26 -38 0 -42 Z" fill="url(#${idPrefix}-leafA)"/>
          <path d="M-36 -6 L-12 -3 M-34 14 L-11 11 M36 -4 L13 -1 M33 16 L12 13" stroke="#E9E4D8" stroke-width="4.8" stroke-linecap="round"/>
          <ellipse cx="-14" cy="-16" rx="4.5" ry="2.4" fill="#E9E4D8"/>
          <path d="M0 -36 V34" stroke="#6FA677" stroke-width="1.6" opacity="0.75"/>
        </g>
        <g transform="translate(252,110) rotate(44)">
          <path d="M0 -40 C24 -36 40 -10 36 18 C32 35 14 44 0 37 C-14 44 -32 35 -36 18 C-40 -10 -24 -36 0 -40 Z" fill="url(#${idPrefix}-leafA)"/>
          <path d="M-34 -4 L-12 -1 M-31 15 L-11 12 M34 -6 L12 -2 M31 14 L11 11" stroke="#E2DBD0" stroke-width="4.5" stroke-linecap="round"/>
          <path d="M0 -34 V32" stroke="#76AF7E" stroke-width="1.5" opacity="0.7"/>
        </g>
        <g transform="translate(188,100) rotate(6)">
          <path d="M0 -48 C30 -44 48 -14 43 20 C38 40 17 52 0 43 C-17 52 -38 40 -43 20 C-48 -14 -30 -44 0 -48 Z" fill="url(#${idPrefix}-leafB)"/>
          <path d="M-41 -10 L-15 -6 M-39 11 L-13 9 M-32 28 L-12 24 M41 -8 L15 -4 M39 13 L14 10 M31 29 L13 24" stroke="#EBE6DA" stroke-width="4.8" stroke-linecap="round"/>
          <ellipse cx="14" cy="-20" rx="5" ry="2.6" transform="rotate(-12 14 -20)" fill="#EBE6DA"/>
          <ellipse cx="-14" cy="-22" rx="4.5" ry="2.4" transform="rotate(14 -14 -22)" fill="#EBE6DA"/>
          <path d="M0 -42 V38" stroke="#92C798" stroke-width="1.8" opacity="0.8"/>
        </g>
        <g transform="translate(132,144) rotate(-22) scale(0.76)">
          <path d="M0 -42 C26 -38 42 -12 38 18 C34 36 15 46 0 38 C-15 46 -34 36 -38 18 C-42 -12 -26 -38 0 -42 Z" fill="url(#${idPrefix}-leafB)"/>
          <path d="M-35 -2 L-13 0 M35 -2 L13 0 M30 18 L12 15" stroke="#E4DDD0" stroke-width="4.5" stroke-linecap="round"/>
          <path d="M0 -34 V32" stroke="#94C89A" stroke-width="1.6" opacity="0.75"/>
        </g>
        <g transform="translate(226,148) rotate(26) scale(0.72)">
          <path d="M0 -40 C24 -36 40 -12 36 16 C32 34 14 42 0 35 C-14 42 -32 34 -36 16 C-40 -12 -24 -36 0 -40 Z" fill="url(#${idPrefix}-leafA)"/>
          <path d="M-33 0 L-12 2 M33 -2 L12 1" stroke="#DBD3C6" stroke-width="4.4" stroke-linecap="round"/>
          <path d="M0 -32 V30" stroke="#79B182" stroke-width="1.6" opacity="0.7"/>
        </g>
        <ellipse cx="180" cy="222" rx="41" ry="7.5" fill="#9E5135"/>
        <ellipse cx="180" cy="220" rx="39" ry="6.5" fill="#C46E4E"/>
        <path d="M141 164 L219 164 L210 218 C209 221 198 223 180 223 C162 223 151 221 150 218 Z" fill="url(#${idPrefix}-pot)"/>
        <g stroke="#7C3C24" stroke-width="1.2" opacity="0.22">
          <line x1="154" y1="168" x2="159" y2="219"/>
          <line x1="167" y1="168" x2="169" y2="220"/>
          <line x1="180" y1="168" x2="180" y2="221"/>
          <line x1="193" y1="168" x2="191" y2="220"/>
          <line x1="206" y1="168" x2="201" y2="219"/>
        </g>
        <path d="M148 168 L155 215" stroke="#F6C8B0" stroke-width="5" stroke-linecap="round" opacity="0.26"/>
        <ellipse cx="180" cy="164" rx="41" ry="8" fill="#523E32"/>
        <path d="M138 159 C138 155 157 153 180 153 C203 153 222 155 222 159 L221 168 C221 172 203 174 180 174 C157 174 139 172 139 168 Z" fill="url(#${idPrefix}-pot)"/>
        <ellipse cx="180" cy="159" rx="39" ry="6.2" fill="#4B382C"/>
        <circle cx="166" cy="159" r="1.4" fill="#D4C8B8" opacity="0.65"/>
        <circle cx="192" cy="161" r="1.2" fill="#D4C8B8" opacity="0.6"/>
      </svg>
    `;
  }

  // Fiddle Leaf Fig Portrait
  function fiddleLeafPhotoSVG(idPrefix = "fig", showYellowLeaf = false) {
    return `
      <svg viewBox="0 0 360 250" preserveAspectRatio="xMidYMid slice" width="100%" height="100%">
        <defs>
          <linearGradient id="${idPrefix}-bg" x1="0" y1="0" x2="1" y2="1">
            <stop offset="0%" stop-color="#F1EDE4"/>
            <stop offset="100%" stop-color="#DFD7C8"/>
          </linearGradient>
          <linearGradient id="${idPrefix}-wood" x1="0" y1="0" x2="0" y2="1">
            <stop offset="0%" stop-color="#D7C3AA"/>
            <stop offset="100%" stop-color="#BA9E7F"/>
          </linearGradient>
          <linearGradient id="${idPrefix}-stone" x1="0" y1="0" x2="1" y2="0.2">
            <stop offset="0%" stop-color="#F1EDE5"/>
            <stop offset="55%" stop-color="#DED8CC"/>
            <stop offset="100%" stop-color="#BDB5A6"/>
          </linearGradient>
          <linearGradient id="${idPrefix}-leaf1" x1="0" y1="0" x2="1" y2="1">
            <stop offset="0%" stop-color="#4B8050"/>
            <stop offset="100%" stop-color="#22492A"/>
          </linearGradient>
          <linearGradient id="${idPrefix}-leaf2" x1="0" y1="0" x2="0.8" y2="1">
            <stop offset="0%" stop-color="#5C935F"/>
            <stop offset="100%" stop-color="#2B5B35"/>
          </linearGradient>
          <linearGradient id="${idPrefix}-yellow" x1="0" y1="0" x2="1" y2="1">
            <stop offset="0%" stop-color="#6A9352"/>
            <stop offset="52%" stop-color="#D2B04C"/>
            <stop offset="88%" stop-color="#C28A32"/>
            <stop offset="100%" stop-color="#8C5824"/>
          </linearGradient>
        </defs>
        <rect width="360" height="250" fill="url(#${idPrefix}-bg)"/>
        <polygon points="0,0 135,0 245,215 80,215" fill="#FFFDF7" opacity="0.48"/>
        <rect x="262" y="28" width="76" height="96" rx="4" fill="#FAF8F3" stroke="#D5CCBC" stroke-width="2"/>
        <rect x="272" y="38" width="56" height="76" fill="#EBE5DA"/>
        <rect x="0" y="198" width="360" height="52" fill="url(#${idPrefix}-wood)"/>
        <line x1="0" y1="198.5" x2="360" y2="198.5" stroke="#EFE5D7" stroke-width="1.5"/>
        <ellipse cx="184" cy="222" rx="52" ry="10" fill="#544232" opacity="0.22"/>
        <path d="M180 162 C180 128 178 96 180 56" stroke="#6E5540" stroke-width="6" stroke-linecap="round"/>
        <path d="M179 124 L145 104 M180 108 L216 90 M179 84 L154 64" stroke="#6E5540" stroke-width="3.2" stroke-linecap="round"/>
        <g transform="translate(152,58) rotate(-32)">
          <path d="M0 -34 C16 -32 24 -16 18 -2 C15 6 22 18 16 30 C10 38 -10 38 -16 30 C-22 18 -15 6 -18 -2 C-24 -16 -16 -32 0 -34 Z" fill="url(#${idPrefix}-leaf1)"/>
          <path d="M0 -28 V30 M0 -10 L-12 -16 M0 -8 L12 -14 M0 8 L-13 4 M0 10 L13 5" stroke="#A7CF9E" stroke-width="1.3" opacity="0.65"/>
        </g>
        <g transform="translate(212,62) rotate(28)">
          <path d="M0 -34 C16 -32 24 -16 18 -2 C15 6 22 18 16 30 C10 38 -10 38 -16 30 C-22 18 -15 6 -18 -2 C-24 -16 -16 -32 0 -34 Z" fill="url(#${idPrefix}-leaf2)"/>
          <path d="M0 -28 V30 M0 -10 L-12 -16 M0 -8 L12 -14 M0 8 L-13 4 M0 10 L13 5" stroke="#B6DAB0" stroke-width="1.3" opacity="0.7"/>
        </g>
        <g transform="translate(132,102) rotate(-52)">
          <path d="M0 -36 C18 -34 26 -16 20 -2 C16 6 24 20 18 32 C10 40 -10 40 -18 32 C-24 20 -16 6 -20 -2 C-26 -16 -18 -34 0 -36 Z" fill="url(#${idPrefix}-leaf2)"/>
          <path d="M0 -30 V32 M0 -12 L-14 -18 M0 -10 L14 -16 M0 10 L-14 5 M0 12 L14 6" stroke="#B4D8AE" stroke-width="1.4" opacity="0.72"/>
        </g>
        <g transform="translate(232,104) rotate(48)">
          <path d="M0 -36 C18 -34 26 -16 20 -2 C16 6 24 20 18 32 C10 40 -10 40 -18 32 C-24 20 -16 6 -20 -2 C-26 -16 -18 -34 0 -36 Z" fill="${showYellowLeaf ? `url(#${idPrefix}-yellow)` : `url(#${idPrefix}-leaf1)`}"/>
          <path d="M0 -30 V32 M0 -12 L-14 -18 M0 -10 L14 -16 M0 10 L-14 5 M0 12 L14 6" stroke="${showYellowLeaf ? '#EAD289' : '#A7CF9E'}" stroke-width="1.4" opacity="0.72"/>
        </g>
        <g transform="translate(182,88) rotate(4)">
          <path d="M0 -38 C20 -36 28 -16 22 -2 C17 6 26 22 19 34 C11 42 -11 42 -19 34 C-26 22 -17 6 -22 -2 C-28 -16 -20 -36 0 -38 Z" fill="url(#${idPrefix}-leaf2)"/>
          <path d="M0 -32 V34 M0 -14 L-15 -20 M0 -12 L15 -18 M0 10 L-15 5 M0 12 L15 6" stroke="#C0E2BA" stroke-width="1.5" opacity="0.78"/>
        </g>
        <g transform="translate(152,134) rotate(-26) scale(0.84)">
          <path d="M0 -34 C16 -32 24 -16 18 -2 C15 6 22 18 16 30 C10 38 -10 38 -16 30 C-22 18 -15 6 -18 -2 C-24 -16 -16 -32 0 -34 Z" fill="url(#${idPrefix}-leaf1)"/>
          <path d="M0 -28 V30 M0 -8 L-12 -14 M0 10 L12 6" stroke="#A7CF9E" stroke-width="1.3" opacity="0.65"/>
        </g>
        <rect x="142" y="154" width="76" height="66" rx="12" fill="url(#${idPrefix}-stone)"/>
        <ellipse cx="180" cy="156" rx="38" ry="6.5" fill="#4D3B30"/>
        <g fill="#7F7669" opacity="0.38">
          <circle cx="155" cy="172" r="1.1"/><circle cx="168" cy="186" r="1.2"/><circle cx="192" cy="176" r="1"/>
          <circle cx="204" cy="194" r="1.3"/><circle cx="162" cy="204" r="1.1"/><circle cx="185" cy="208" r="1"/>
        </g>
        <rect x="149" y="164" width="6" height="48" rx="3" fill="#FFFFFF" opacity="0.38"/>
      </svg>
    `;
  }

  // Healthy Leaf Close-up (Nov 28 baseline)
  function healthyLeafCloseUpSVG(idPrefix = "hlf") {
    return `
      <svg viewBox="0 0 220 150" preserveAspectRatio="xMidYMid slice" width="100%" height="100%">
        <defs>
          <linearGradient id="${idPrefix}-bg" x1="0" y1="0" x2="1" y2="1">
            <stop offset="0%" stop-color="#ECE7DC"/>
            <stop offset="100%" stop-color="#D7CFC0"/>
          </linearGradient>
          <linearGradient id="${idPrefix}-blade" x1="0.1" y1="0.2" x2="0.95" y2="0.85">
            <stop offset="0%" stop-color="#295B35"/>
            <stop offset="55%" stop-color="#3E7A4A"/>
            <stop offset="100%" stop-color="#4F8F57"/>
          </linearGradient>
        </defs>
        <rect width="220" height="150" fill="url(#${idPrefix}-bg)"/>
        <ellipse cx="26" cy="138" rx="58" ry="32" fill="#5A4638" opacity="0.45"/>
        <path d="M12 112 C38 100 58 92 76 82" stroke="#5A4736" stroke-width="5.5" stroke-linecap="round"/>
        <path d="M64 82 C78 46 112 24 152 28 C182 31 204 50 207 72 C210 96 186 120 150 124 C114 128 78 110 64 82 Z" fill="url(#${idPrefix}-blade)"/>
        <path d="M66 82 C110 77 156 73 202 70" stroke="#C6E4BE" stroke-width="2.2" stroke-linecap="round" opacity="0.82"/>
        <g stroke="#C6E4BE" stroke-width="1.2" stroke-linecap="round" opacity="0.58">
          <path d="M96 79 C104 62 114 48 124 38"/>
          <path d="M126 76 C136 58 148 44 160 36"/>
          <path d="M158 73 C168 60 176 50 186 45"/>
          <path d="M98 81 C106 96 118 108 130 115"/>
          <path d="M130 78 C142 94 152 105 166 112"/>
        </g>
      </svg>
    `;
  }

  // Yellowing Leaf Close-up (Today)
  function yellowingLeafCloseUpSVG(idPrefix = "ylf") {
    return `
      <svg viewBox="0 0 220 150" preserveAspectRatio="xMidYMid slice" width="100%" height="100%">
        <defs>
          <linearGradient id="${idPrefix}-bg" x1="0" y1="0" x2="1" y2="1">
            <stop offset="0%" stop-color="#E7E1D5"/>
            <stop offset="100%" stop-color="#CFC6B7"/>
          </linearGradient>
          <linearGradient id="${idPrefix}-blade" x1="0.1" y1="0.2" x2="0.95" y2="0.85">
            <stop offset="0%" stop-color="#356A40"/>
            <stop offset="44%" stop-color="#53824A"/>
            <stop offset="70%" stop-color="#D2B14E"/>
            <stop offset="90%" stop-color="#C28833"/>
            <stop offset="100%" stop-color="#8A5424"/>
          </linearGradient>
        </defs>
        <rect width="220" height="150" fill="url(#${idPrefix}-bg)"/>
        <ellipse cx="26" cy="138" rx="58" ry="32" fill="#5A4638" opacity="0.52"/>
        <path d="M12 112 C38 100 58 92 76 82" stroke="#5A4736" stroke-width="5.5" stroke-linecap="round"/>
        <path d="M64 82 C78 46 112 24 152 28 C182 31 204 50 207 72 C210 96 186 120 150 124 C114 128 78 110 64 82 Z" fill="url(#${idPrefix}-blade)"/>
        <path d="M182 50 C196 55 206 66 203 80 C195 78 188 70 182 50 Z" fill="#7D4924" opacity="0.74"/>
        <ellipse cx="174" cy="92" rx="10" ry="5.5" transform="rotate(-15 174 92)" fill="#9E682B" opacity="0.50"/>
        <path d="M66 82 C110 77 156 73 202 70" stroke="#D9E2B6" stroke-width="2.2" stroke-linecap="round" opacity="0.82"/>
        <g stroke="#D9E2B6" stroke-width="1.2" stroke-linecap="round" opacity="0.55">
          <path d="M96 79 C104 62 114 48 124 38"/>
          <path d="M126 76 C136 58 148 44 160 36"/>
          <path d="M158 73 C168 60 176 50 186 45"/>
          <path d="M98 81 C106 96 118 108 130 115"/>
          <path d="M130 78 C142 94 152 105 166 112"/>
        </g>
      </svg>
    `;
  }

  // Golden Pothos Portrait
  function pothosPhotoSVG(idPrefix = "pot") {
    return `
      <svg viewBox="0 0 180 180" preserveAspectRatio="xMidYMid slice" width="100%" height="100%">
        <defs>
          <linearGradient id="${idPrefix}-bg" x1="0" y1="0" x2="1" y2="1">
            <stop offset="0%" stop-color="#F2EFE7"/>
            <stop offset="100%" stop-color="#E2DACB"/>
          </linearGradient>
          <linearGradient id="${idPrefix}-cer" x1="0" y1="0" x2="1" y2="0.2">
            <stop offset="0%" stop-color="#FBF9F5"/>
            <stop offset="100%" stop-color="#DBD4C7"/>
          </linearGradient>
        </defs>
        <rect width="180" height="180" fill="url(#${idPrefix}-bg)"/>
        <rect x="0" y="138" width="180" height="42" fill="#D5C0A7"/>
        <ellipse cx="92" cy="154" rx="36" ry="8" fill="#5D4936" opacity="0.22"/>
        <path d="M58 92 H122 L116 149 C115 153 105 155 90 155 C75 155 65 153 64 149 Z" fill="url(#${idPrefix}-cer)"/>
        <ellipse cx="90" cy="92" rx="32" ry="6" fill="#4D3C30"/>
        <path d="M74 90 C54 96 42 122 46 154 M96 90 C118 96 134 120 130 150 M86 88 C82 64 62 46 48 44 M94 88 C102 62 122 48 136 52" stroke="#35683D" stroke-width="2.8" fill="none" stroke-linecap="round"/>
        ${[
          [56,54,-38,"#427E49"],[88,46,8,"#529254"],[124,56,36,"#386E40"],
          [44,104,-58,"#4A884E"],[68,88,-16,"#5A9B5B"],[112,86,20,"#3E7745"],
          [134,112,48,"#4D8C50"],[50,136,-30,"#3A7142"],[126,140,34,"#559457"]
        ].map(([x,y,r,c]) => `
          <g transform="translate(${x},${y}) rotate(${r})">
            <path d="M0 -18 C12 -18 18 -4 14 8 C10 16 2 21 0 23 C-2 21 -10 16 -14 8 C-18 -4 -12 -18 0 -18 Z" fill="${c}"/>
            <path d="M-4 -8 C0 -4 5 2 7 9" stroke="#C8D37E" stroke-width="2.6" stroke-linecap="round" opacity="0.65"/>
            <path d="M0 -14 V19" stroke="#9AC996" stroke-width="1" opacity="0.6"/>
          </g>
        `).join("")}
      </svg>
    `;
  }

  // Snake Plant Portrait
  function snakePlantPhotoSVG(idPrefix = "snk") {
    return `
      <svg viewBox="0 0 180 180" preserveAspectRatio="xMidYMid slice" width="100%" height="100%">
        <rect width="180" height="180" fill="#EFECE4"/>
        <rect x="0" y="138" width="180" height="42" fill="#D4C2AB"/>
        <ellipse cx="90" cy="154" rx="34" ry="7" fill="#5D4936" opacity="0.20"/>
        <path d="M74 102 C68 68 66 42 74 26 C82 42 84 68 82 102 Z" fill="#2F623B"/>
        <path d="M90 102 C86 58 88 30 96 18 C104 34 104 62 98 102 Z" fill="#3D7849"/>
        <path d="M104 102 C108 66 114 44 118 32 C122 48 118 72 112 102 Z" fill="#2C5C38"/>
        <path d="M82 102 C80 72 82 48 87 36 C92 50 93 74 90 102 Z" fill="#518D58"/>
        <path d="M74 26 C82 42 84 68 82 102" stroke="#C9CE7E" stroke-width="2" fill="none" opacity="0.75"/>
        <path d="M96 18 C104 34 104 62 98 102" stroke="#C9CE7E" stroke-width="2" fill="none" opacity="0.75"/>
        <rect x="60" y="96" width="60" height="58" rx="10" fill="#E3DDD1" stroke="#CFC7B8"/>
        <ellipse cx="90" cy="97" rx="30" ry="5.5" fill="#4D3C30"/>
      </svg>
    `;
  }

  // Sunlit Living Room Wide Photo
  function livingRoomWideSVG(idPrefix = "rm") {
    return `
      <svg viewBox="0 0 360 185" preserveAspectRatio="xMidYMid slice" width="100%" height="100%">
        <defs>
          <linearGradient id="${idPrefix}-wall" x1="0" y1="0" x2="1" y2="0.4">
            <stop offset="0%" stop-color="#EAE5DA"/>
            <stop offset="68%" stop-color="#F4F1EA"/>
            <stop offset="100%" stop-color="#FAF8F4"/>
          </linearGradient>
          <linearGradient id="${idPrefix}-sky" x1="0" y1="0" x2="0" y2="1">
            <stop offset="0%" stop-color="#E4EDF5"/>
            <stop offset="65%" stop-color="#F5F0E3"/>
            <stop offset="100%" stop-color="#FBEED4"/>
          </linearGradient>
          <linearGradient id="${idPrefix}-sunbeam" x1="1" y1="0" x2="0.1" y2="1">
            <stop offset="0%" stop-color="#FFF5D9" stop-opacity="0.65"/>
            <stop offset="65%" stop-color="#FAE8BD" stop-opacity="0.20"/>
            <stop offset="100%" stop-color="#FAE8BD" stop-opacity="0"/>
          </linearGradient>
          <linearGradient id="${idPrefix}-floor" x1="0" y1="0" x2="0" y2="1">
            <stop offset="0%" stop-color="#DECBB4"/>
            <stop offset="100%" stop-color="#C8AF91"/>
          </linearGradient>
        </defs>
        <rect width="360" height="142" fill="url(#${idPrefix}-wall)"/>
        <polygon points="274,0 360,0 360,185 274,141" fill="#EFECE4"/>
        <line x1="274" y1="0" x2="274" y2="141" stroke="#DDD6C8" stroke-width="1.2"/>
        <polygon points="292,14 352,6 352,155 292,134" fill="url(#${idPrefix}-sky)"/>
        <polygon points="292,14 352,6 352,155 292,134" fill="none" stroke="#FFFFFF" stroke-width="4"/>
        <line x1="322" y1="10" x2="322" y2="145" stroke="#FFFFFF" stroke-width="3"/>
        <line x1="292" y1="73" x2="352" y2="77" stroke="#FFFFFF" stroke-width="3"/>
        <path d="M282 10 L306 10 C302 64 298 104 304 146 L280 142 Z" fill="#FFFFFF" opacity="0.72"/>
        <polygon points="0,141 274,141 360,185 0,185" fill="url(#${idPrefix}-floor)"/>
        <line x1="0" y1="141" x2="274" y2="141" stroke="#C5B6A2" stroke-width="1"/>
        <polygon points="292,14 292,134 96,185 12,185 198,98" fill="url(#${idPrefix}-sunbeam)"/>
        <g transform="translate(8, 16)">
          <rect x="44" y="64" width="94" height="7" rx="2" fill="#C7AD8E"/>
          <rect x="74" y="42" width="22" height="22" rx="4" fill="#F5F2EB" stroke="#DCD5C9"/>
          <g fill="#3E7545">
            <circle cx="77" cy="40" r="6"/><circle cx="86" cy="37" r="7"/><circle cx="94" cy="42" r="6"/>
            <circle cx="70" cy="56" r="4.5"/><circle cx="66" cy="72" r="4.2"/><circle cx="64" cy="86" r="3.8"/>
          </g>
        </g>
        <rect x="42" y="112" width="112" height="36" rx="4" fill="#C8AD8D"/>
        <line x1="98" y1="112" x2="98" y2="148" stroke="#B09373" stroke-width="1.2"/>
        <line x1="50" y1="148" x2="46" y2="160" stroke="#9B7E60" stroke-width="3" stroke-linecap="round"/>
        <line x1="146" y1="148" x2="150" y2="160" stroke="#9B7E60" stroke-width="3" stroke-linecap="round"/>
        <rect x="116" y="90" width="24" height="22" rx="4" fill="#BD6645"/>
        <g fill="#2C6038">
          <ellipse cx="116" cy="78" rx="12" ry="9" transform="rotate(-24 116 78)"/>
          <ellipse cx="130" cy="72" rx="13" ry="10" transform="rotate(10 130 72)" fill="#427F4D"/>
          <ellipse cx="141" cy="82" rx="11" ry="8" transform="rotate(32 141 82)"/>
        </g>
        <ellipse cx="212" cy="164" rx="22" ry="5" fill="#634D38" opacity="0.22"/>
        <rect x="196" y="130" width="32" height="34" rx="6" fill="#E6E1D6" stroke="#CBC4B7"/>
        <line x1="212" y1="130" x2="212" y2="72" stroke="#6B533E" stroke-width="3.2"/>
        <g fill="#356B3E">
          <ellipse cx="200" cy="106" rx="12" ry="8" transform="rotate(-28 200 106)"/>
          <ellipse cx="224" cy="102" rx="12" ry="8" transform="rotate(26 224 102)" fill="#4A8550"/>
          <ellipse cx="202" cy="84" rx="11" ry="7.5" transform="rotate(-18 202 84)"/>
          <ellipse cx="222" cy="80" rx="11" ry="7.5" transform="rotate(22 222 80)"/>
          <ellipse cx="212" cy="68" rx="10" ry="12" fill="#528F58"/>
        </g>
      </svg>
    `;
  }

  return {
    statusBarHTML,
    splitNavHTML,
    icons,
    mascotPotSVG,
    monsteraPhotoSVG,
    fiddleLeafPhotoSVG,
    healthyLeafCloseUpSVG,
    yellowingLeafCloseUpSVG,
    pothosPhotoSVG,
    snakePlantPhotoSVG,
    livingRoomWideSVG
  };
})();
