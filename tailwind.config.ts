import type { Config } from "tailwindcss";
import tailwindcssAnimate from "tailwindcss-animate";

const config: Config = {
  darkMode: "class",
  content: [
    "./src/**/*.{ts,tsx}",
  ],
  theme: {
    container: {
      center: true,
      padding: "1.5rem",
      screens: { "2xl": "1400px" },
    },
    extend: {
      // One scale. Body sizes sit at 1.5 line-height, headings and figures between 1.1 and 1.25.
      fontSize: {
        xs: ["0.75rem", "1.5"], sm: ["0.875rem", "1.5"], base: ["1rem", "1.5"],
        lg: ["1.125rem", "1.25"], xl: ["1.375rem", "1.2"], "2xl": ["1.625rem", "1.2"],
        "3xl": ["2rem", "1.15"], "4xl": ["2.75rem", "1.1"],
      },
      transitionTimingFunction: { DEFAULT: "cubic-bezier(0.25, 1, 0.5, 1)" },
      fontFamily: {
        sans: ["var(--font-body)", "system-ui", "Arial", "sans-serif"],
        display: ["var(--font-display)", "system-ui", "Arial", "sans-serif"],
      },
      colors: {
        gold: {
          50: "hsl(var(--gold-50))",
          100: "hsl(var(--gold-100))",
          200: "hsl(var(--gold-200))",
          300: "hsl(var(--gold-300))",
          400: "hsl(var(--gold-400))",
          500: "hsl(var(--gold-500))",
          600: "hsl(var(--gold-600))",
          700: "hsl(var(--gold-700))",
          800: "hsl(var(--gold-800))",
          900: "hsl(var(--gold-900))",
        },
        // Legacy Collection names now resolve to the shared tokens, so any stray `text-brand` / `bg-paper` still themes correctly.
        brand: "hsl(var(--primary))",
        ink: "hsl(var(--foreground))",
        paper: "hsl(var(--background))",
        border: "hsl(var(--border))",
        input: "hsl(var(--input))",
        ring: "hsl(var(--ring))",
        background: "hsl(var(--background))",
        foreground: "hsl(var(--foreground))",
        primary: {
          DEFAULT: "hsl(var(--primary))",
          foreground: "hsl(var(--primary-foreground))",
        },
        secondary: {
          DEFAULT: "hsl(var(--secondary))",
          foreground: "hsl(var(--secondary-foreground))",
        },
        muted: {
          DEFAULT: "hsl(var(--muted))",
          foreground: "hsl(var(--muted-foreground))",
        },
        accent: {
          DEFAULT: "hsl(var(--accent))",
          foreground: "hsl(var(--accent-foreground))",
        },
        destructive: {
          DEFAULT: "hsl(var(--destructive))",
          foreground: "hsl(var(--destructive-foreground))",
        },
        success: {
          DEFAULT: "hsl(var(--success))",
          foreground: "hsl(var(--success-foreground))",
        },
        warning: {
          DEFAULT: "hsl(var(--warning))",
          foreground: "hsl(var(--warning-foreground))",
        },
        card: {
          DEFAULT: "hsl(var(--card))",
          foreground: "hsl(var(--card-foreground))",
        },
        popover: {
          DEFAULT: "hsl(var(--popover))",
          foreground: "hsl(var(--popover-foreground))",
        },
      },
      borderRadius: {
        lg: "var(--radius)",
        md: "calc(var(--radius) - 5px)",
        sm: "calc(var(--radius) - 8px)",
        xl: "calc(var(--radius) + 8px)",
        "2xl": "calc(var(--radius) + 18px)",
      },
      boxShadow: {
        // Emporum depth: a hairline top highlight plus a long, soft, dark drop. Values come from CSS
        // variables so light mode can use a gentler ink shadow instead of near-black.
        soft: "var(--shadow-soft)",
        "soft-lg": "var(--shadow-lift)",
        glow: "0 14px 34px hsl(var(--accent) / 0.19)",
      },
      keyframes: {
        "fade-in": { from: { opacity: "0" }, to: { opacity: "1" } },
        // `scale`, not `transform`: the dialog is centred with a transform that an animated transform would overwrite.
        "scale-in": { from: { opacity: "0", scale: "0.96" }, to: { opacity: "1", scale: "1" } },
        stamp: { from: { opacity: "0", transform: "scale(1.4) rotate(-10deg)" }, to: { opacity: "1", transform: "none" } },
        settle: { from: { opacity: "0", transform: "translateY(10px)" }, to: { opacity: "1", transform: "none" } },
      },
      animation: {
        "fade-in": "fade-in 0.15s cubic-bezier(0.25, 1, 0.5, 1)",
        "scale-in": "scale-in 0.2s cubic-bezier(0.25, 1, 0.5, 1)",
        stamp: "stamp 0.5s cubic-bezier(0.16, 1, 0.3, 1) both",
        settle: "settle 0.5s cubic-bezier(0.16, 1, 0.3, 1) both",
      },
    },
  },
  plugins: [tailwindcssAnimate],
};

export default config;
