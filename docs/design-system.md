# Agoré V1 Design System

**Status:** V1 foundation baseline
**Authority:** This document implements the visual-system direction in the Agoré V1 Master Specification & Development Roadmap. It does not replace that specification or approve a pixel-locked redesign.

## 1. Design direction

Agoré V1 uses a blue-led identity, neutral surfaces, clear information hierarchy, and light and dark themes. The existing responsive application and component patterns are the starting point. Retain working interactions and established product behaviour while consolidating new work onto shared semantic tokens.

The approved account-context accents are:

| Context | Accent direction | V1 use |
| --- | --- | --- |
| Personal | Dark blue | Included |
| Creator | Teal | Included |
| Organization | Golden yellow | Included |
| Agoré Official | Royal purple | Official account identity |
| Business | Copper | V2 only |
| Institution | Forest green | V2 only |

Context accents identify the active account experience. They do not imply verification, privilege, safety status, or ranking advantage. Business and Institution treatments must not be introduced as V1 account types.

## 2. Theme model

The application already supports light, dark, and system through the root data-theme attribute. The CSS variables in app/globals.css remain the source of truth:

- Light and dark palettes define the same semantic roles.
- System mode follows prefers-color-scheme.
- Components must not assume that a particular surface is always white or black.
- Theme selection and persistence stay in the existing account-settings flow.

Do not create a separate theme state inside individual features.

## 3. Semantic tokens

app/globals.css exposes the palette through Tailwind CSS v4 @theme inline. New components should prefer these utilities over hard-coded color values.

| Semantic role | Tailwind utility examples | Intended use |
| --- | --- | --- |
| App canvas | bg-background, text-foreground | Main page background and default text |
| Base surface | bg-surface | Standard cards and panels |
| Raised surface | bg-surface-raised | Inputs, menus, overlays, elevated cards |
| Muted surface | bg-surface-muted, bg-surface-soft | Secondary panels and subtle grouping |
| Borders | border-border, border-border-strong | Default and emphasized boundaries |
| Secondary text | text-muted, text-muted-strong | Supporting labels and metadata |
| Primary action | bg-accent, text-accent, text-accent-strong | Links, primary controls, selected state |
| Accent tint | bg-accent-soft | Selected surfaces and low-emphasis emphasis |
| Destructive state | text-danger, bg-danger-soft | Destructive actions and error messaging |
| Positive state | text-success, bg-success-soft | Confirmed success and completion feedback |

The same semantic utility must remain correct in light, dark, and system themes. Do not replace the semantic role with a literal color just to make a component look correct in one theme.

### Shape and typography

The shared theme exposes font-sans, rounded-control, and rounded-card. Use the existing Tailwind spacing scale and typography scale unless a documented component need requires a measured extension. Avoid introducing a second spacing or radius system at feature level.

## 4. Component rules

- Prefer shared controls and layout primitives over page-specific copies.
- Keep interaction states consistent: default, hover, focus-visible, pressed, disabled, loading, and error.
- Keyboard focus must remain visible. Never remove the browser outline without an equivalent visible focus treatment.
- Form fields require persistent labels, understandable validation, and associated error text.
- Do not communicate state through color alone; pair it with text, an icon with an accessible name, or another clear indicator.
- Use comfortable touch targets, with 44 × 44 CSS pixels as the preferred target where layout permits.
- Respect reduced-motion preferences. Motion must not be the only way information is conveyed.
- Dialogs, menus, and popovers must support keyboard navigation, sensible focus entry and return, and appropriate accessible semantics.
- Preserve responsive behaviour for mobile, tablet, and desktop.

## 5. Accessibility and acceptance

The V1 accessibility target is WCAG 2.2 AA. New shared components should be reviewed for:

1. Text and non-text contrast in every supported theme.
2. Keyboard operation and visible focus.
3. Labels, names, roles, and state announcements for assistive technology.
4. Reflow and usable controls at narrow viewport widths and browser zoom.
5. Reduced motion and non-colour status communication.

A design token or component is not considered accepted solely because it compiles. Check it in light, dark, and system themes and in the layouts where it is used.

## 6. Change control

Extend the semantic palette only when a genuinely distinct role is required. Record the role, rationale, theme values, accessibility review, and affected components. Do not add a colour merely to decorate a page.

Keep visual refinements incremental. A large-scale redesign, new account type, new monetisation treatment, or V2-only context requires a separate product decision.
