using System;
using System.Drawing;
using System.Windows.Forms;

namespace Sidesnip
{
    /// <summary>The system-wide keyboard shortcut. Keys.None: switched off.</summary>
    sealed class HotKey : NativeWindow, IDisposable
    {
        /// <summary>Not Alt+A or Ctrl+Alt+A, which WeChat and QQ use for their screenshots.</summary>
        public const Keys Standard = Keys.Control | Keys.Shift | Keys.A;
        const int WM_HOTKEY = 0x312, Id = 1;
        const uint NoRepeat = 0x4000;
        readonly Action pressed;

        /// <summary>What the user wants, also while another program has it.</summary>
        public Keys Combo { get; private set; }
        public bool Working { get; private set; }

        public HotKey(Action onPressed)
        {
            pressed = onPressed;
            CreateHandle(new CreateParams { Parent = (IntPtr)(-3) });       // a window for messages only, never visible
        }

        /// <summary>False when another program already has this shortcut.</summary>
        public bool Set(Keys k)
        {
            Pause();
            Combo = k;
            if (k == Keys.None) return true;
            uint mods = ((k & Keys.Alt) != 0 ? 1u : 0) | ((k & Keys.Control) != 0 ? 2u : 0) | ((k & Keys.Shift) != 0 ? 4u : 0);
            return Working = Native.RegisterHotKey(Handle, Id, mods | NoRepeat, (uint)(k & Keys.KeyCode));
        }

        public void Pause()
        {
            if (Working) Native.UnregisterHotKey(Handle, Id);
            Working = false;
        }

        protected override void WndProc(ref Message m)
        {
            if (m.Msg == WM_HOTKEY) { if (Working) pressed(); return; }
            base.WndProc(ref m);
        }

        public void Dispose() { Pause(); DestroyHandle(); }

        // ---------- names and rules ----------

        static bool IsFunctionKey(Keys code) { return code >= Keys.F1 && code <= Keys.F24; }

        public static bool IsModifier(Keys code)
        {
            return code == Keys.ControlKey || code == Keys.ShiftKey || code == Keys.Menu || code == Keys.LWin || code == Keys.RWin || code == Keys.None;
        }

        public static string Name(Keys k)
        {
            if (k == Keys.None) return "未设置";
            Keys code = k & Keys.KeyCode;
            string s;
            switch (code)
            {
                case Keys.Space: s = "空格"; break;
                case Keys.Return: s = "Enter"; break;
                case Keys.Back: s = "Backspace"; break;
                case Keys.PageUp: s = "PageUp"; break;
                case Keys.PageDown: s = "PageDown"; break;
                case Keys.Left: s = "←"; break;
                case Keys.Right: s = "→"; break;
                case Keys.Up: s = "↑"; break;
                case Keys.Down: s = "↓"; break;
                default:
                    // Digits and punctuation: what the keyboard layout has on this key.
                    uint c = code >= Keys.D0 && code <= Keys.D9 || code >= Keys.Oem1 && code <= Keys.Oem102 ? Native.MapVirtualKey((uint)code, 2) & 0x7FFF : 0;
                    s = c > 32 ? ((char)c).ToString() : code.ToString();
                    break;
            }
            return ((k & Keys.Control) != 0 ? "Ctrl+" : "") + ((k & Keys.Alt) != 0 ? "Alt+" : "") + ((k & Keys.Shift) != 0 ? "Shift+" : "") + s;
        }

        /// <summary>Why this would be a bad choice, or null. The key is taken away from every other program.</summary>
        public static string Problem(Keys k)
        {
            Keys code = k & Keys.KeyCode, mods = k & Keys.Modifiers;
            if (IsModifier(code)) return "请再按一个键";
            if (mods == Keys.Alt && (code == Keys.F4 || code == Keys.Tab || code == Keys.Space)) return Name(k) + " 是系统按键，请换一个";
            if (IsFunctionKey(code)) return null;
            if ((mods & (Keys.Control | Keys.Alt)) == 0) return "要加上 Ctrl 或 Alt，不然会影响打字";
            if (mods == Keys.Control) return Name(k) + " 可能是别的软件的常用键，请再加一个 Alt 或 Shift";
            return null;
        }
    }

    /// <summary>Waits for a new shortcut. The present one rests meanwhile, so that it can be pressed too.</summary>
    sealed class KeyDialog : Form
    {
        readonly HotKey key;
        readonly Keys old;
        readonly Label now = new Label { AutoSize = true, Margin = new Padding(0, 0, 0, 6) };
        readonly Label note = new Label { AutoSize = true, Margin = new Padding(0, 0, 0, 14) };
        bool chosen;

        public KeyDialog(HotKey k)
        {
            key = k; old = k.Combo;
            key.Pause();
            Text = "Sidesnip 截图快捷键";
            Font = SystemFonts.MessageBoxFont;
            AutoScaleMode = AutoScaleMode.Font;
            FormBorderStyle = FormBorderStyle.FixedDialog;
            StartPosition = FormStartPosition.CenterScreen;
            MaximizeBox = MinimizeBox = ShowInTaskbar = false;
            TopMost = true;
            AutoSize = true; AutoSizeMode = AutoSizeMode.GrowAndShrink;
            Padding = new Padding(18);

            now.Text = "当前：" + HotKey.Name(old);
            Say("请直接按下新的组合键，例如 Ctrl+Shift+A。按 Esc 取消。", false);
            var off = new Button { Text = "停用快捷键", AutoSize = true, Enabled = old != Keys.None };
            var cancel = new Button { Text = "取消", AutoSize = true };
            off.Click += delegate { Choose(Keys.None); };
            cancel.Click += delegate { Close(); };
            var buttons = new FlowLayoutPanel { AutoSize = true, AutoSizeMode = AutoSizeMode.GrowAndShrink, WrapContents = false, Margin = Padding.Empty };
            buttons.Controls.Add(off); buttons.Controls.Add(cancel);
            var all = new FlowLayoutPanel { AutoSize = true, AutoSizeMode = AutoSizeMode.GrowAndShrink, FlowDirection = FlowDirection.TopDown, WrapContents = false, Location = new Point(18, 18) };
            all.Controls.Add(now); all.Controls.Add(note); all.Controls.Add(buttons);
            Controls.Add(all);
        }

        void Say(string s, bool bad) { note.Text = s; note.ForeColor = bad ? Color.Firebrick : SystemColors.ControlText; }

        void Choose(Keys k)
        {
            if (!key.Set(k)) { Say(HotKey.Name(k) + " 已被其他程序占用，请换一个", true); return; }
            chosen = true;
            DialogResult = DialogResult.OK;
            Close();
        }

        /// <summary>Every key ends up here, before any button sees it.</summary>
        public void Press(Keys k)
        {
            Keys code = k & Keys.KeyCode;
            if (HotKey.IsModifier(code) || code == Keys.ProcessKey) return;
            if (k == Keys.Escape) { Close(); return; }
            string p = HotKey.Problem(k);
            if (p != null) Say(p, true); else Choose(k);
        }

        protected override bool ProcessCmdKey(ref Message m, Keys k) { Press(k); return true; }

        protected override void OnFormClosed(FormClosedEventArgs e)
        {
            if (!chosen) key.Set(old);
            base.OnFormClosed(e);
        }
    }
}
