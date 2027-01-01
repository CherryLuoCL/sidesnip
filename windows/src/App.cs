using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Security.Principal;
using System.Text;
using System.Threading;
using System.Windows.Forms;
using Microsoft.Win32;

namespace Sidesnip
{
    /// <summary>
    /// Watches the mouse side buttons system-wide. Runs on its own thread so that a busy UI can
    /// never delay the pointer or make Windows drop the hook.
    /// </summary>
    sealed class MouseHook : IDisposable
    {
        public volatile bool Enabled = true;
        public volatile int Button = 2;      // 1 = back (rear side button), 2 = forward (front side button)
        readonly Action pressed;
        readonly Native.HookProc proc;
        IntPtr hook;
        uint threadId;
        bool swallowUp;
        readonly ManualResetEvent ready = new ManualResetEvent(false);
        public bool Installed { get { return hook != IntPtr.Zero; } }

        public MouseHook(Action onPressed)
        {
            pressed = onPressed; proc = Callback;
            var t = new Thread(Run) { IsBackground = true, Priority = ThreadPriority.Highest, Name = "MouseHook" };
            t.Start();
            ready.WaitOne();
        }

        void Install()
        {
            if (hook != IntPtr.Zero) Native.UnhookWindowsHookEx(hook);
            hook = Native.SetWindowsHookEx(14, proc, Native.GetModuleHandle(null), 0);
        }

        void Run()
        {
            threadId = Native.GetCurrentThreadId();
            Install();
            Native.SetTimer(IntPtr.Zero, IntPtr.Zero, 60000, IntPtr.Zero);   // re-arm in case Windows dropped the hook
            ready.Set();
            Native.MSG m;
            while (Native.GetMessage(out m, IntPtr.Zero, 0, 0) > 0)
            {
                if (m.message == 0x113) Install(); else Native.DispatchMessage(ref m);
            }
            if (hook != IntPtr.Zero) Native.UnhookWindowsHookEx(hook);
        }

        IntPtr Callback(int code, IntPtr w, IntPtr l)
        {
            int msg = (int)w;
            if (code >= 0 && (msg == 0x20B || msg == 0x20C))
            {
                var d = (Native.MSLLHOOKSTRUCT)Marshal.PtrToStructure(l, typeof(Native.MSLLHOOKSTRUCT));
                if ((int)(d.mouseData >> 16) == Button)
                {
                    if (msg == 0x20B && Enabled) { swallowUp = true; pressed(); return (IntPtr)1; }
                    if (msg == 0x20C && swallowUp) { swallowUp = false; return (IntPtr)1; }
                }
            }
            return Native.CallNextHookEx(hook, code, w, l);
        }

        public void Dispose() { Native.PostThreadMessage(threadId, 0x12, IntPtr.Zero, IntPtr.Zero); }
    }

    static class Startup
    {
        const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run", Name = "Sidesnip", OldName = "SideSnap";       // called so until 1.1

        public static bool IsAdmin
        {
            get { using (WindowsIdentity id = WindowsIdentity.GetCurrent()) return new WindowsPrincipal(id).IsInRole(WindowsBuiltInRole.Administrator); }
        }

        static int Schtasks(string args)
        {
            var si = new ProcessStartInfo(Path.Combine(Environment.SystemDirectory, "schtasks.exe"), args) { UseShellExecute = false, CreateNoWindow = true };
            using (Process p = Process.Start(si)) { p.WaitForExit(); return p.ExitCode; }
        }

        static string RunValue(string name = Name)
        {
            using (RegistryKey k = Registry.CurrentUser.OpenSubKey(RunKey)) return k == null ? null : k.GetValue(name) as string;
        }

        public static bool HasTask { get { return Schtasks("/query /tn " + Name) == 0; } }
        public static bool Enabled { get { return RunValue() != null || HasTask; } }

        static string Quoted { get { return "\"" + Application.ExecutablePath + "\" --quiet"; } }

        /// <summary>If the program was moved or still has an entry under its old name, point the start-up entry at this one.</summary>
        public static void Repair()
        {
            if (RunValue(OldName) != null)
            {
                SetRun(true);
                using (RegistryKey k = Registry.CurrentUser.CreateSubKey(RunKey)) k.DeleteValue(OldName, false);
            }
            if (IsAdmin && Schtasks("/query /tn " + OldName) == 0) { Set(true); Schtasks("/delete /f /tn " + OldName); }
            string v = RunValue();
            if (v != null && v != Quoted) SetRun(true);
        }

        static void SetRun(bool on)
        {
            using (RegistryKey k = Registry.CurrentUser.CreateSubKey(RunKey))
                if (on) k.SetValue(Name, Quoted); else k.DeleteValue(Name, false);
        }

        /// <summary>Elevated: a logon task, so it starts elevated without a prompt. Otherwise: the per-user Run key.</summary>
        public static void Set(bool on)
        {
            if (!on)
            {
                SetRun(false);
                if (HasTask && Schtasks("/delete /f /tn " + Name) != 0)
                    throw new InvalidOperationException("删除管理员自启任务失败，请先用托盘菜单“以管理员身份重启”再关闭。");
                return;
            }
            if (!IsAdmin) { SetRun(true); return; }
            string user = System.Security.SecurityElement.Escape(WindowsIdentity.GetCurrent().Name);
            string xml = "<?xml version=\"1.0\" encoding=\"UTF-16\"?><Task version=\"1.2\" xmlns=\"http://schemas.microsoft.com/windows/2004/02/mit/task\">"
                + "<Triggers><LogonTrigger><Enabled>true</Enabled><UserId>" + user + "</UserId></LogonTrigger></Triggers>"
                + "<Principals><Principal id=\"A\"><UserId>" + user + "</UserId><LogonType>InteractiveToken</LogonType><RunLevel>HighestAvailable</RunLevel></Principal></Principals>"
                + "<Settings><DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries><StopIfGoingOnBatteries>false</StopIfGoingOnBatteries><ExecutionTimeLimit>PT0S</ExecutionTimeLimit><Priority>4</Priority></Settings>"
                + "<Actions Context=\"A\"><Exec><Command>" + System.Security.SecurityElement.Escape(Application.ExecutablePath) + "</Command><Arguments>--quiet</Arguments></Exec></Actions></Task>";
            string f = Path.GetTempFileName();
            try
            {
                File.WriteAllText(f, xml, Encoding.Unicode);
                if (Schtasks("/create /f /tn " + Name + " /xml \"" + f + "\"") != 0) throw new InvalidOperationException("创建自启任务失败。");
            }
            finally { File.Delete(f); }
            SetRun(false);
        }
    }

    sealed class App : ApplicationContext
    {
        static readonly string LocalData = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), DataDir = Path.Combine(LocalData, "Sidesnip");
        static string SettingsFile { get { return Path.Combine(DataDir, "settings.txt"); } }

        readonly NotifyIcon tray = new NotifyIcon();
        readonly Control ui = new Control();
        readonly MouseHook hook;
        readonly HotKey hotKey;
        readonly EventWaitHandle signal;
        Overlay overlay;
        LongShot longShot;
        IntPtr previous;                 // window to give the focus back to
        bool capturing, choosingKey;
        int size, color;

        App(EventWaitHandle captureSignal, bool quiet)
        {
            ui.CreateControl();
            IntPtr force = ui.Handle;
            signal = captureSignal;
            hook = new MouseHook(delegate { ui.BeginInvoke((Action)Trigger); });
            hotKey = new HotKey(delegate { ui.BeginInvoke((Action)Trigger); });
            Keys combo = LoadSettings();
            bool free = hotKey.Set(combo);
            BuildTray();
            ThreadPool.RegisterWaitForSingleObject(signal, delegate { ui.BeginInvoke((Action)Trigger); }, null, -1, false);
            try { Startup.Repair(); } catch (Exception ex) { Log(ex); }
            if (!hook.Installed) Notify("侧键监听启动失败，请重启本程序。", ToolTipIcon.Error);
            else if (!free) Notify("快捷键 " + HotKey.Name(combo) + " 已被其他程序占用，可在托盘菜单里换一个。侧键照常可用。", ToolTipIcon.Warning);
            else if (!quiet) Notify("已在后台运行，按鼠标" + ButtonName + (hotKey.Working ? "或 " + HotKey.Name(combo) + " " : "") + "即可截图。", ToolTipIcon.Info);
        }

        string ButtonName { get { return hook.Button == 2 ? "前侧键" : "后侧键"; } }

        // ---------- capture flow ----------

        /// <summary>What the side button and the shortcut do depends on what is on screen.</summary>
        void Trigger()
        {
            if (longShot != null) { longShot.Finish(LongEnd.Copy); return; }
            if (overlay != null) { overlay.SideButton(); return; }
            Capture();
        }

        void Capture()
        {
            if (capturing || overlay != null || longShot != null) return;
            capturing = true;
            try
            {
                Rectangle vs = SystemInformation.VirtualScreen;
                Surface shot = Surface.Capture(vs);              // first of all, so open menus and tooltips are kept
                previous = Native.GetForegroundWindow();
                Open(shot, null, Rectangle.Empty);
            }
            catch (Exception ex)
            {
                if (overlay != null) { overlay.Dispose(); overlay = null; }
                Log(ex);
                Notify("截图失败：" + ex.Message, ToolTipIcon.Error);
            }
            finally { capturing = false; }
        }

        void Open(Surface shot, Bitmap longImage, Rectangle region)
        {
            overlay = new Overlay(shot, SystemInformation.VirtualScreen, longImage == null ? WindowFinder.Snapshot() : null,
                Screen.AllScreens.Select(s => s.Bounds), longImage, region) { size = size, color = color };
            overlay.Done = Finished;
            overlay.FormClosed += delegate { overlay = null; };
            overlay.Show();
            Native.ForceForeground(overlay.Handle);
        }

        void Finished(Outcome o, Bitmap b, Rectangle where)
        {
            if (overlay.size != size || overlay.color != color) { size = overlay.size; color = overlay.color; SaveSettings(); }
            if (previous != IntPtr.Zero) Native.SetForegroundWindow(previous);
            switch (o)
            {
                case Outcome.Copy: using (b) CopyImage(b); break;
                case Outcome.Long:
                    longShot = new LongShot(where, Screen.FromRectangle(where).Bounds, Native.ScaleAt(new Point(where.X + where.Width / 2, where.Y + where.Height / 2)));
                    longShot.Done = delegate(Bitmap r, LongEnd how)
                    {
                        longShot = null;
                        if (r == null) { if (how != LongEnd.Cancel) Notify("长截图失败，请重试。", ToolTipIcon.Error); return; }
                        using (r)
                        {
                            if (how == LongEnd.Edit) Open(Surface.Capture(SystemInformation.VirtualScreen), r, where);
                            else if (how == LongEnd.Save) SaveDialog(null, r);
                            else CopyImage(r);
                        }
                    };
                    longShot.Show();
                    break;
            }
        }

        void CopyImage(Bitmap b)
        {
            if (!CopyToClipboard(b)) Notify("复制失败：剪贴板正被其他程序占用，请再截一次。", ToolTipIcon.Error);
        }

        public static bool CopyToClipboard(Bitmap b)
        {
            return TryClipboard(delegate
            {
                var png = new MemoryStream();
                b.Save(png, ImageFormat.Png);
                var d = new DataObject();
                d.SetData(DataFormats.Bitmap, true, b);     // for ordinary apps
                d.SetData("PNG", false, png);               // lossless, for browsers and Office
                Clipboard.SetDataObject(d, true, 10, 60);
            });
        }

        public static bool TryClipboard(Action a)
        {
            try { a(); return true; }
            catch (ExternalException ex) { Log(ex); return false; }
        }

        public static bool SaveDialog(IWin32Window owner, Bitmap b)
        {
            using (var d = new SaveFileDialog())
            {
                d.Title = "保存截图";
                d.Filter = "PNG 图片|*.png|JPEG 图片|*.jpg|BMP 图片|*.bmp";
                d.FileName = "截图_" + DateTime.Now.ToString("yyyyMMdd_HHmmss");
                d.InitialDirectory = Environment.GetFolderPath(Environment.SpecialFolder.MyPictures);
                d.AddExtension = true;
                if (d.ShowDialog(owner) != DialogResult.OK) return false;
                try { SaveImage(b, d.FileName); return true; }
                catch (Exception ex)
                {
                    Log(ex);
                    MessageBox.Show(owner, "保存失败：" + ex.Message, "Sidesnip", MessageBoxButtons.OK, MessageBoxIcon.Error);
                    return false;
                }
            }
        }

        public static void SaveImage(Bitmap b, string file)
        {
            string e = Path.GetExtension(file).ToLowerInvariant();
            if (e == ".jpg" || e == ".jpeg")
            {
                ImageCodecInfo codec = ImageCodecInfo.GetImageEncoders().First(c => c.FormatID == ImageFormat.Jpeg.Guid);
                using (var p = new EncoderParameters(1))
                {
                    p.Param[0] = new EncoderParameter(System.Drawing.Imaging.Encoder.Quality, 95L);
                    b.Save(file, codec, p);
                }
            }
            else b.Save(file, e == ".bmp" ? ImageFormat.Bmp : ImageFormat.Png);
        }

        // ---------- tray, settings ----------

        void Notify(string text, ToolTipIcon icon) { tray.ShowBalloonTip(4000, "Sidesnip 侧键截图", text, icon); }

        void BuildTray()
        {
            var m = new ContextMenuStrip();
            m.Items.Add("立即截图", null, delegate { After(250, Capture); });
            m.Items.Add("3 秒后截图", null, delegate { After(3000, Capture); });
            m.Items.Add(new ToolStripSeparator());
            var on = new ToolStripMenuItem("启用侧键截图") { Checked = true };
            on.Click += delegate { hook.Enabled = on.Checked = !on.Checked; tray.Text = Tip(); };
            m.Items.Add(on);
            var which = new ToolStripMenuItem("触发按键");
            for (int i = 2; i >= 1; i--)
            {
                int b = i;
                var it = new ToolStripMenuItem(b == 2 ? "前侧键（前进）" : "后侧键（后退）");
                it.Click += delegate { hook.Button = b; SaveSettings(); tray.Text = Tip(); };
                which.DropDownItems.Add(it);
            }
            which.DropDownOpening += delegate
            {
                ((ToolStripMenuItem)which.DropDownItems[0]).Checked = hook.Button == 2;
                ((ToolStripMenuItem)which.DropDownItems[1]).Checked = hook.Button == 1;
            };
            m.Items.Add(which);
            var keys = new ToolStripMenuItem();
            keys.Click += delegate { ChooseKey(); };
            m.Items.Add(keys);
            m.Items.Add(new ToolStripSeparator());
            var auto = new ToolStripMenuItem(Startup.IsAdmin ? "开机自动启动（管理员）" : "开机自动启动");
            auto.Click += delegate
            {
                try { Startup.Set(!Startup.Enabled); }
                catch (Exception ex) { Log(ex); Notify(ex.Message, ToolTipIcon.Error); }
            };
            m.Items.Add(auto);
            var admin = new ToolStripMenuItem(Startup.IsAdmin ? "已是管理员身份" : "以管理员身份重启") { Enabled = !Startup.IsAdmin };
            admin.Click += delegate
            {
                try
                {
                    Process.Start(new ProcessStartInfo(Application.ExecutablePath, "--wait") { Verb = "runas", UseShellExecute = true });
                    Quit();
                }
                catch (System.ComponentModel.Win32Exception) { }     // user declined the prompt
            };
            m.Items.Add(admin);
            m.Items.Add("退出", null, delegate { Quit(); });
            Action name = delegate { keys.Text = "截图快捷键：" + HotKey.Name(hotKey.Combo) + (hotKey.Working || hotKey.Combo == Keys.None ? "…" : "（被占用）…"); };
            name();
            m.Opening += delegate { auto.Checked = Startup.Enabled; name(); };

            tray.Icon = MakeIcon();
            tray.Text = Tip();
            tray.ContextMenuStrip = m;
            tray.MouseDoubleClick += delegate(object s, MouseEventArgs e) { if (e.Button == MouseButtons.Left) After(250, Capture); };
            tray.Visible = true;
        }

        string Tip()
        {
            string key = hotKey.Working ? HotKey.Name(hotKey.Combo) + " " : "";
            if (!hook.Enabled && key == "") return "Sidesnip 截图 - 已暂停";
            return "Sidesnip 截图 - " + (hook.Enabled ? ButtonName + (key == "" ? "" : "或 ") : "") + key + "触发";
        }

        void ChooseKey()
        {
            if (choosingKey) return;                 // the tray menu still works while the window is open
            choosingKey = true;
            try { using (var d = new KeyDialog(hotKey)) if (d.ShowDialog() == DialogResult.OK) SaveSettings(); }
            finally { choosingKey = false; tray.Text = Tip(); }
        }

        static void After(int ms, Action a)
        {
            var t = new System.Windows.Forms.Timer { Interval = ms };
            t.Tick += delegate { t.Dispose(); a(); };
            t.Start();
        }

        void Quit() { tray.Visible = false; hook.Dispose(); hotKey.Dispose(); ExitThread(); }

        /// <summary>Returns the saved shortcut.</summary>
        Keys LoadSettings()
        {
            Keys combo = HotKey.Standard;
            try
            {
                string file = File.Exists(SettingsFile) ? SettingsFile : Path.Combine(LocalData, @"SideSnap\settings.txt");     // from before the new name
                if (!File.Exists(file)) return combo;
                foreach (string line in File.ReadAllLines(file))
                {
                    string[] p = line.Split('=');
                    int v;
                    if (p.Length != 2 || !int.TryParse(p[1], out v)) continue;
                    if (p[0] == "button" && (v == 1 || v == 2)) hook.Button = v;
                    if (p[0] == "size" && v >= 0 && v < Theme.Sizes.Length) size = v;
                    if (p[0] == "color" && v >= 0 && v < Theme.Palette.Length) color = v;
                    if (p[0] == "hotkey" && (v == 0 || HotKey.Problem((Keys)v) == null)) combo = (Keys)v;
                }
            }
            catch (IOException ex) { Log(ex); }
            return combo;
        }

        void SaveSettings()
        {
            try
            {
                Directory.CreateDirectory(DataDir);
                File.WriteAllLines(SettingsFile, new[] { "button=" + hook.Button, "size=" + size, "color=" + color, "hotkey=" + (int)hotKey.Combo });
            }
            catch (IOException ex) { Log(ex); }
        }

        public static void Log(Exception ex)
        {
            try
            {
                Directory.CreateDirectory(DataDir);
                File.AppendAllText(Path.Combine(DataDir, "error.log"), DateTime.Now + " " + ex + Environment.NewLine);
            }
            catch (IOException) { }
        }

        /// <summary>A long page running through a viewfinder, in blue on white; the same drawing as in the Mac version's Logo.swift.</summary>
        public static void DrawLogo(Graphics g, float s)
        {
            bool small = s <= 40;                       // fewer and thicker parts; the page is 4 of 16 pixels wide, so its edges stay sharp
            GraphicsState was = g.Save();
            g.SmoothingMode = SmoothingMode.AntiAlias;
            g.PixelOffsetMode = PixelOffsetMode.HighQuality;
            g.ScaleTransform(s / 1024, s / 1024);
            using (var tile = Theme.Round(new RectangleF(28, 28, 968, 968), 218))
            using (var edge = new Pen(Color.FromArgb(small ? 41 : 20, 11, 42, 91), small ? 20 : 3)) { g.FillPath(Brushes.White, tile); g.DrawPath(edge, tile); }
            g.TranslateTransform(512, 512); g.ScaleTransform(1.175f, 1.175f); g.TranslateTransform(-512, -512);
            using (var page = Theme.Round(small ? new RectangleF(403, 190, 218, 644) : new RectangleF(408, 226, 208, 572), 48))
            using (var pale = new SolidBrush(Color.FromArgb(166, 205, 255))) g.FillPath(pale, page);
            using (var blue = new LinearGradientBrush(new PointF(0, 180), new PointF(0, 844), Color.FromArgb(79, 163, 255), Theme.Accent))
            using (var pen = new Pen(blue, small ? 80 : 54) { StartCap = LineCap.Round, EndCap = LineCap.Round, LineJoin = LineJoin.Round })
            {
                g.FillRectangle(blue, small ? new RectangleF(403, 322, 218, 380) : new RectangleF(408, 366, 208, 292));
                float w = small ? 286 : 242, h = small ? 190 : 146, arm = small ? 84 : 78, r = 32;
                for (int i = -1; i <= 1; i += 2)
                    for (int j = -1; j <= 1; j += 2)
                    {
                        float x = 512 + i * w, y = 512 + j * h;
                        using (var p = new GraphicsPath())
                        {
                            p.AddLine(x - i * arm, y, x - i * r * 1.8f, y);
                            p.AddBezier(x - i * r * 1.8f, y, x - i * r * .6f, y, x, y - j * r * .6f, x, y - j * r * 1.8f);
                            p.AddLine(x, y - j * r * 1.8f, x, y - j * arm);
                            g.DrawPath(pen, p);
                        }
                    }
            }
            if (!small)
                for (int i = 0; i < 3; i++)
                    using (var line = Theme.Round(new RectangleF(452, 424 + i * 72, i == 2 ? 76 : 120, 32), 16)) g.FillPath(Brushes.White, line);
            g.Restore(was);
        }

        static Icon MakeIcon()
        {
            int n = Math.Max(16, SystemInformation.SmallIconSize.Width);
            using (var b = new Bitmap(n, n))
            {
                using (Graphics g = Graphics.FromImage(b)) DrawLogo(g, n);
                IntPtr h = b.GetHicon();
                try { using (Icon i = Icon.FromHandle(h)) return (Icon)i.Clone(); }
                finally { Native.DestroyIcon(h); }
            }
        }

        [STAThread]
        static void Main(string[] args)
        {
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            Application.SetUnhandledExceptionMode(UnhandledExceptionMode.CatchException);
            Application.ThreadException += delegate(object s, ThreadExceptionEventArgs e) { Log(e.Exception); };

            bool created;
            // Still the old name, so that a copy from before never runs beside this one: both would answer the button.
            using (var signal = new EventWaitHandle(false, EventResetMode.AutoReset, @"Local\SideSnap.Capture"))
            using (var mutex = new Mutex(false, @"Local\SideSnap.Single", out created))
            {
                bool mine;
                try { mine = mutex.WaitOne(args.Contains("--wait") ? 8000 : 0); }
                catch (AbandonedMutexException) { mine = true; }
                if (!mine)
                {
                    if (!args.Contains("--quiet")) signal.Set();   // already running: ask that copy to capture
                    return;
                }
                try { Application.Run(new App(signal, args.Contains("--quiet"))); }
                finally { mutex.ReleaseMutex(); }
            }
        }
    }
}
