# Third-Party Notices

Bifu incorporates protocol designs and open-source components from the following projects:

1. **Zhihu++** (https://github.com/zly2006/zhihu-plus-plus)
   - License: GNU Affero General Public License v3.0 (AGPL-3.0)
   - Protocol reference for Zhihu Web/Mobile signing, login, session refresh, feed parsing, notifications, and online history.

2. **prism_ui** (https://github.com/chen08209/prism_ui / FlClash)
   - License: GNU General Public License v3.0 (GPL-3.0)
   - Flutter UI widget system, liquid glass navigation dock, surfaces, and transitions.
   - Vendored snapshot in this repository at `packages/prism_ui` (from the FlClash checkout, including local fixes).

3. **dynamic_color** (FlClash plugin / Material Foundation)
   - License: Apache License 2.0
   - Android 12+ Monet wallpaper seed color extraction.
   - Vendored in this repository at `packages/dynamic_color`.

Because Bifu builds upon AGPL-3.0 and GPL-3.0 components, Bifu is distributed under **AGPL-3.0** (see `LICENSE`).
