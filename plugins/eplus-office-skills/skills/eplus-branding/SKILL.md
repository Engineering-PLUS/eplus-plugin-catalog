---
name: eplus-branding
description: Apply EPLUS colors, logos and typography to documents, slides and apps, using Arial so they stay editable in Bluebeam and on any machine.
when_to_use: Use this whenever the output must stay editable or render correctly across applications and machines that do not support installed custom fonts — for example a PowerPoint exported to PDF and reopened in Bluebeam, AutoCAD, or on a reviewer's computer. Applies the EPLUS corporate brand guidelines, color palette, and logos using only default, universally-available system fonts (Arial and standard sans-serif fallbacks), never the custom Montserrat/Sui Generis company fonts. Optimized for web, Microsoft Teams, Windows apps (WPF), PowerPoint/Office, PDF deliverables, and pyRevit (XAML/Python) extensions.
---

# EPLUS Branding Skill Workflow (Default-Fonts Edition)

Style documents, slides, PDFs and apps to the EPLUS Brand Guidelines using **default, universally-available system fonts**, so that everything is portable and all text stays editable for other people and in other applications.

**Why this edition exists:** The custom company fonts (`Montserrat`, `Sui Generis`) are not supported by many applications even when the font files are installed. A common failure: a PowerPoint styled in Montserrat is exported to PDF and reopened in Bluebeam, where the text can no longer be edited because Bluebeam does not support that font. This edition avoids that entirely by mapping the brand hierarchy onto `Arial` and standard fallbacks.

## Step 1: Context Gathering
- Read the `brand-summary.md` file located in this skill's directory to load the exact color palette (Blue: #666f89, accent Green: #3c7d7f, etc.), the color role/proportion rules, and the default-font typography hierarchy.
- Identify the user's current framework: Are they building a web app (HTML/CSS), a Teams app, a Windows app (WPF), an Office/PowerPoint deliverable, a PDF, or a pyRevit extension (XAML/Python)?
- **No font opt-in is required.** This edition always uses default system fonts, so proceed directly without asking whether to install company fonts. (If the user explicitly asks for the Montserrat/Sui Generis fonts, explain that EPLUS deliverables use Arial so the text stays editable in Bluebeam and on other machines, and continue with Arial.)

## Step 2: Pick the logo and put it in the work

**Where the files are.** In the desktop app's bash sandbox this skill's folder is always

```bash
B="$HOME/mnt/.local-plugins/marketplaces/eplus-claude-plugins/plugins/eplus-office-skills/skills/eplus-branding"
ls "$B/assets/logos"
```

Use that path; do not search for it. (`Read` and `Glob` take the Windows path shown when this skill loaded.)

**Which file.** Use one of these and nothing else:

| Where it goes | File in `assets/logos/` |
|---|---|
| White or light background (the default: documents, slides, pages) | `EPlus-Logo.png` |
| Dark or blue background | `EPlus-Logo-White.png` |
| One-line header bar on a dark background | `EPlus-Logo-H-White.png` |
| Black-and-white output | `EPlus-Logo-Black.png` |
| Small square spot: app icon, favicon, profile picture | `EPlus-Icon.png` (black: `EPlus-Icon-Black.png`) |
| Block with the web address, light background | `EPlus-Logo-URL-3.5x2.25.jpg` |
| Block with the web address, blue background | `EPlus-Logo-URL-3.5x2.25-Rev.jpg` |

**Never use the `EPlus-Type-Logo...` files.** They are the words "ENGINEERING PLUS" without the EP icon, and the brand rules forbid showing the text alone. The `...CMYK...` files are for print shops: they show the wrong blue on screen and in Office.

**How it gets in.**
1. **Word, PowerPoint, Excel, PDF:** embed the image in the file, at its own proportions. Work in a scratch folder and leave no loose logo file beside the user's document.
2. **A web page, app or pyRevit project:** copy the logo into the project (for example `assets/logos/`) and refer to it with a relative path. Never put a path to this skill's folder in what you deliver: it does not exist on other machines.
3. **Fonts:** nothing to copy or embed. Brand typography uses system fonts only.

## Step 3: Tech-Specific Implementations

### For pyRevit (XAML / Python)
- Generate XAML that references the local image/logo using a relative path, or instruct the user on how to bind the image path dynamically using Python's `__file__` directory context.
- Colors in XAML must use the exact EPLUS Hex codes (e.g., `<SolidColorBrush Color="#666f89"/>`).
- Set the `FontFamily` property to `Arial` (e.g., `FontFamily="Arial"`). Use `FontWeight="Bold"` for headlines, headings, and sub-headings — differentiate headlines by size, never with `Arial Black`.

### For Web / Teams Apps (HTML / CSS)
- Ensure all `<img src="...">` tags point to the local project folder (e.g., `./assets/logos/EPlus-Logo.png`).
- Apply the brand font with a portable stack and **no** `@font-face` declarations: `font-family: Arial, Helvetica, "Liberation Sans", sans-serif;`. Differentiate the hierarchy with `font-weight` and `text-transform`, not custom faces.

### For Office / PowerPoint / PDF Deliverables
- Set fonts to `Arial` throughout so the document round-trips to PDF and reopens as editable text in Bluebeam and other reviewers.
- Use `Arial Bold` for headlines (larger size), sub-headings, and section headings, and `Arial Regular` for body copy. Never `Arial Black` — renderers without it substitute unpredictably (LibreOffice falls back to a serif face).
- Do not embed or substitute custom fonts; rely on the system Arial that is present on essentially all target machines.

## Step 4: UI Generation Rules
- **Colors:** Strictly use the HEX colors provided in `brand-summary.md`. Never hallucinate brand colors. Follow the **Color Roles & Proportions** table: the design is blue-and-grey led. Green `#3c7d7f` is an accent used **sparingly** — only to make a special section/callout stand out and for header/footer graphics. Never use green for body text, headings, links, buttons, or table headers; when in doubt, use Blue `#666f89`.
- **Logos:** Ensure logos are implemented without distortion (maintain aspect ratio). Choose the file from the table in Step 2.
- **Typography:** Apply the brand hierarchy using default fonts only — `Arial Bold` for headlines (differentiated by size), sub-headlines, and section headings (Title Case or ALL CAPS, not exceeding headline size), and `Arial Regular` for body copy (sentence case). Never use `Arial Black`, and never declare, embed, or reference `Montserrat` or `Sui Generis` in this edition.
