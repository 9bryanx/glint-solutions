// Starts Glint Solutions: loads the PowerShell engine that ships with Windows and runs
// the script stored inside this .exe. Nothing is downloaded or written to disk to start.
using System;
using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;

[assembly: AssemblyTitle("Glint Solutions")]
[assembly: AssemblyProduct("Glint Solutions")]
[assembly: AssemblyDescription("Tune-up tool for Windows 10 and 11")]
[assembly: AssemblyVersion("1.2.0.0")]
[assembly: AssemblyFileVersion("1.2.0.0")]
#if !TEST
[assembly: System.Runtime.Versioning.TargetFramework(".NETFramework,Version=v4.8", FrameworkDisplayName = ".NET Framework 4.8")]
#endif

public static class Launcher
{
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    static extern int MessageBoxW(IntPtr owner, string text, string caption, uint type);

    static byte[] Read(string name)
    {
        using (Stream s = Assembly.GetExecutingAssembly().GetManifestResourceStream(name))
        using (MemoryStream m = new MemoryStream()) { s.CopyTo(m); return m.ToArray(); }
    }
    static object Call(object target, Type type, string method, Type[] types, params object[] args)
    {
        // GetMethod alone is not enough: PowerShell has both Invoke() and a generic Invoke<T>()
        foreach (MethodInfo m in type.GetMethods())
        {
            if (m.Name != method || m.IsGenericMethodDefinition) continue;
            ParameterInfo[] p = m.GetParameters();
            bool same = p.Length == types.Length;
            for (int i = 0; same && i < p.Length; i++) same = p[i].ParameterType == types[i];
            if (same) return m.Invoke(target, args);
        }
        throw new MissingMethodException(type.Name, method);
    }

    [STAThread]
    public static int Main(string[] args)
    {
        try
        {
            // Lets Windows' own signed modules load on PCs where scripts are switched off. This process only.
            Environment.SetEnvironmentVariable("PSExecutionPolicyPreference", "Bypass");
            Assembly sma = Assembly.Load("System.Management.Automation, Version=3.0.0.0, Culture=neutral, PublicKeyToken=31bf3856ad364e35");
            Type factory = sma.GetType("System.Management.Automation.Runspaces.RunspaceFactory", true);
            Type runspace = sma.GetType("System.Management.Automation.Runspaces.Runspace", true);
            Type shell = sma.GetType("System.Management.Automation.PowerShell", true);
            Type options = sma.GetType("System.Management.Automation.Runspaces.PSThreadOptions", true);

            object rs = Call(null, factory, "CreateRunspace", Type.EmptyTypes);
            runspace.GetProperty("ApartmentState").SetValue(rs, System.Threading.ApartmentState.STA, null);
            runspace.GetProperty("ThreadOptions").SetValue(rs, Enum.Parse(options, "UseCurrentThread"), null);
            Call(rs, runspace, "Open", Type.EmptyTypes);
            runspace.GetProperty("DefaultRunspace").SetValue(null, rs, null);

            object state = runspace.GetProperty("SessionStateProxy").GetValue(rs, null);
            Type[] pair = new Type[] { typeof(string), typeof(object) };
            Call(state, state.GetType(), "SetVariable", pair, "LogoBytes", Read("logo.png"));
            Call(state, state.GetType(), "SetVariable", pair, "IconBytes", Read("icon.png"));

            string script = new System.Text.UTF8Encoding(false).GetString(Read("Glint.ps1"));
            object ps = Call(null, shell, "Create", Type.EmptyTypes);
            shell.GetProperty("Runspace").SetValue(ps, rs, null);
            Call(ps, shell, "AddScript", new Type[] { typeof(string) }, script);
            Call(ps, shell, "Invoke", Type.EmptyTypes);
            return 0;
        }
        catch (Exception e)
        {
            while (e.InnerException != null) e = e.InnerException;
            MessageBoxW(IntPtr.Zero, "Glint Solutions could not start.\n\n" + e.Message, "Glint Solutions", 0x10);
            return 1;
        }
    }
}
