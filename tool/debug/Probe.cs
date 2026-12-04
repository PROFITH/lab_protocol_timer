using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;
using Accessibility;

// What a screen reader or another accessibility client asks a window.
public static class Probe
{
    delegate bool EnumProc(IntPtr hwnd, IntPtr lparam);

    [DllImport("user32.dll")]
    static extern bool EnumWindows(EnumProc callback, IntPtr lparam);

    [DllImport("user32.dll")]
    static extern bool EnumChildWindows(IntPtr parent, EnumProc callback, IntPtr lparam);

    [DllImport("user32.dll")]
    static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint pid);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    static extern int GetClassName(IntPtr hwnd, StringBuilder name, int max);

    [DllImport("user32.dll")]
    static extern IntPtr SendMessageTimeout(IntPtr hwnd, uint message, IntPtr wparam, IntPtr lparam, uint flags, uint timeout, out IntPtr result);

    [DllImport("oleacc.dll")]
    static extern int AccessibleObjectFromWindow(IntPtr hwnd, uint id, ref Guid iid, [MarshalAs(UnmanagedType.Interface)] out IAccessible accessible);

    [DllImport("oleacc.dll")]
    static extern int AccessibleChildren(IAccessible container, int start, int count, [Out, MarshalAs(UnmanagedType.LPArray, SizeParamIndex = 2)] object[] children, out int obtained);

    public static List<IntPtr> WindowsOf(uint pid)
    {
        var found = new List<IntPtr>();
        EnumWindows(delegate(IntPtr hwnd, IntPtr l)
        {
            uint owner;
            GetWindowThreadProcessId(hwnd, out owner);
            if (owner == pid)
            {
                found.Add(hwnd);
                EnumChildWindows(hwnd, delegate(IntPtr child, IntPtr l2) { found.Add(child); return true; }, IntPtr.Zero);
            }
            return true;
        }, IntPtr.Zero);
        return found;
    }

    public static string ClassOf(IntPtr hwnd)
    {
        var name = new StringBuilder(256);
        GetClassName(hwnd, name, 256);
        return name.ToString();
    }

    static int Walk(IAccessible node, int depth, ref int budget, StringBuilder log)
    {
        int seen = 1;
        if (budget-- <= 0 || depth > 8)
        {
            return seen;
        }
        try
        {
            object role = node.get_accRole(0);
            string name = node.get_accName(0);
            object state = node.get_accState(0);
            int count = node.accChildCount;
            if (depth < 2)
            {
                string shown = name == null ? "" : (name.Length > 16 ? name.Substring(0, 16) : name);
                log.AppendFormat(" [d{0} role={1} state={2} children={3} name={4}]", depth, role, state, count, shown);
            }
            try
            {
                object focus = node.accFocus;
                if (focus != null && Marshal.IsComObject(focus))
                {
                    Marshal.ReleaseComObject(focus);
                }
            }
            catch (Exception)
            {
            }
            if (count > 0)
            {
                var children = new object[Math.Min(count, 40)];
                int obtained;
                AccessibleChildren(node, 0, children.Length, children, out obtained);
                for (int i = 0; i < obtained; i++)
                {
                    var child = children[i] as IAccessible;
                    if (child != null)
                    {
                        seen += Walk(child, depth + 1, ref budget, log);
                        Marshal.ReleaseComObject(child);
                    }
                }
            }
        }
        catch (Exception e)
        {
            log.AppendFormat(" <{0}>", e.GetType().Name);
        }
        return seen;
    }

    // The accessible object of the window (MSAA), a walk through it, and the
    // message with which UI Automation asks for its root.
    public static string Ask(IntPtr hwnd)
    {
        var log = new StringBuilder();
        Guid iid = new Guid("618736E0-3C3D-11CF-810C-00AA00389B71");
        foreach (uint id in new uint[] { 0xFFFFFFFC, 0x00000000 })
        {
            IAccessible accessible = null;
            int hr;
            try
            {
                hr = AccessibleObjectFromWindow(hwnd, id, ref iid, out accessible);
            }
            catch (Exception e)
            {
                log.AppendFormat(" <{0}>", e.GetType().Name);
                continue;
            }
            log.AppendFormat(" obj{0:X}=0x{1:X8}", id, hr);
            if (hr == 0 && accessible != null)
            {
                int budget = 150;
                int seen = Walk(accessible, 0, ref budget, log);
                log.AppendFormat(" nodes={0}", seen);
                Marshal.ReleaseComObject(accessible);
            }
        }
        IntPtr result;
        IntPtr sent = SendMessageTimeout(hwnd, 0x003D, IntPtr.Zero, new IntPtr(-25), 0x0002, 2000, out result);
        log.AppendFormat(" uia={0}/{1}", sent, result);
        return log.ToString();
    }
}
