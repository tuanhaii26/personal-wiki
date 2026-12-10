// Documented Windows DNS interface APIs: DNS_INTERFACE_SETTINGS3,
// DNS_SERVER_PROPERTY, and DNS_DOH_SERVER_SETTINGS (netioapi.h).
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Runtime.InteropServices;

namespace GoodbyeDPI.Dns
{
    public sealed class DohProperty
    {
        public uint ServerIndex { get; set; }
        public ulong Flags { get; set; }
        public string Template { get; set; }
    }

    public sealed class DohSnapshot
    {
        public string NameServers { get; set; }
        public DohProperty[] Properties { get; set; }
    }

    public static class InterfaceDohApi
    {
        [StructLayout(LayoutKind.Sequential)]
        private struct Settings
        {
            public uint Version;
            public ulong Flags;
            public IntPtr Domain, NameServer, SearchList;
            public uint RegistrationEnabled, RegisterAdapterName, EnableLLMNR, QueryAdapterName;
            public IntPtr ProfileNameServer;
            public uint DisableUnconstrainedQueries;
            public IntPtr SupplementalSearchList;
            public uint ServerPropertyCount;
            public IntPtr ServerProperties;
            public uint ProfileServerPropertyCount;
            public IntPtr ProfileServerProperties;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct ServerProperty
        {
            public uint Version, ServerIndex, Type;
            public IntPtr Data;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct DohSettings
        {
            public IntPtr Template;
            public ulong Flags;
        }

        [DllImport("iphlpapi.dll", ExactSpelling = true)]
        private static extern uint GetInterfaceDnsSettings(Guid adapter, ref Settings settings);

        [DllImport("iphlpapi.dll", ExactSpelling = true)]
        private static extern uint SetInterfaceDnsSettings(Guid adapter, ref Settings settings);

        [DllImport("iphlpapi.dll", ExactSpelling = true)]
        private static extern void FreeInterfaceDnsSettings(ref Settings settings);

        public static DohSnapshot Read(Guid adapter, bool ipv6)
        {
            var settings = new Settings { Version = 3, Flags = ipv6 ? 1UL : 0UL };
            uint error = GetInterfaceDnsSettings(adapter, ref settings);
            if (error != 0) throw new Win32Exception((int)error, "Cannot read interface DoH settings.");
            try
            {
                var properties = new List<DohProperty>();
                int size = Marshal.SizeOf(typeof(ServerProperty));
                for (int i = 0; i < settings.ServerPropertyCount; i++)
                {
                    var property = (ServerProperty)Marshal.PtrToStructure(
                        IntPtr.Add(settings.ServerProperties, i * size), typeof(ServerProperty));
                    if (property.Type != 1 || property.Data == IntPtr.Zero)
                        throw new NotSupportedException("Unsupported DNS interface property; settings were not changed.");
                    var doh = (DohSettings)Marshal.PtrToStructure(property.Data, typeof(DohSettings));
                    properties.Add(new DohProperty {
                        ServerIndex = property.ServerIndex, Flags = doh.Flags,
                        Template = Marshal.PtrToStringUni(doh.Template)
                    });
                }
                return new DohSnapshot {
                    NameServers = Marshal.PtrToStringUni(settings.NameServer),
                    Properties = properties.ToArray()
                };
            }
            finally { FreeInterfaceDnsSettings(ref settings); }
        }

        public static DohSnapshot Automatic(string[] servers)
        {
            return Automatic(servers, false);
        }

        public static DohSnapshot Automatic(string[] servers, bool allowFallback)
        {
            var properties = new DohProperty[servers.Length];
            for (int i = 0; i < servers.Length; i++)
                properties[i] = new DohProperty { ServerIndex = (uint)i,
                    Flags = allowFallback ? 5UL : 1UL, Template = null };
            return new DohSnapshot { NameServers = string.Join(",", servers), Properties = properties };
        }

        public static void Write(Guid adapter, bool ipv6, DohSnapshot snapshot)
        {
            Write(adapter, ipv6, snapshot, false);
        }

        public static void Write(Guid adapter, bool ipv6, DohSnapshot snapshot, bool configureServers)
        {
            string names = snapshot.NameServers;
            // Clearing old DoH properties on a formerly automatic-DNS adapter
            // requires the current server list, without making DNS static.
            if (string.IsNullOrWhiteSpace(names)) names = Read(adapter, ipv6).NameServers;
            if (string.IsNullOrWhiteSpace(names))
            {
                if (snapshot.Properties.Length == 0) return;
                throw new ArgumentException("DoH properties require a DNS server list.");
            }

            var allocations = new List<IntPtr>();
            try
            {
                IntPtr namePointer = Marshal.StringToHGlobalUni(names);
                allocations.Add(namePointer);
                int propertySize = Marshal.SizeOf(typeof(ServerProperty));
                IntPtr propertyArray = IntPtr.Zero;
                if (snapshot.Properties.Length > 0)
                {
                    propertyArray = Marshal.AllocHGlobal(propertySize * snapshot.Properties.Length);
                    allocations.Add(propertyArray);
                }
                for (int i = 0; i < snapshot.Properties.Length; i++)
                {
                    DohProperty saved = snapshot.Properties[i];
                    IntPtr template = IntPtr.Zero;
                    // ENABLE_AUTO requires a NULL template; it is supplied by
                    // the global list of known DoH servers instead.
                    if ((saved.Flags & 1) == 0 && !string.IsNullOrEmpty(saved.Template))
                    {
                        template = Marshal.StringToHGlobalUni(saved.Template);
                        allocations.Add(template);
                    }
                    IntPtr data = Marshal.AllocHGlobal(Marshal.SizeOf(typeof(DohSettings)));
                    allocations.Add(data);
                    Marshal.StructureToPtr(new DohSettings { Template = template, Flags = saved.Flags }, data, false);
                    Marshal.StructureToPtr(new ServerProperty {
                        Version = 1, ServerIndex = saved.ServerIndex, Type = 1, Data = data
                    }, IntPtr.Add(propertyArray, i * propertySize), false);
                }
                // Install DNS addresses and their DoH properties together.
                // Restore uses the three-argument overload (no NAMESERVER flag)
                // so restoring encryption metadata cannot make DHCP DNS static.
                var settings = new Settings {
                    Version = 3, Flags = 0x1000UL | (ipv6 ? 1UL : 0UL) | (configureServers ? 2UL : 0UL),
                    NameServer = namePointer, ServerPropertyCount = (uint)snapshot.Properties.Length,
                    ServerProperties = propertyArray
                };
                uint error = SetInterfaceDnsSettings(adapter, ref settings);
                if (error != 0) throw new Win32Exception((int)error, "Cannot set interface DoH settings.");
            }
            finally
            {
                foreach (IntPtr allocation in allocations) Marshal.FreeHGlobal(allocation);
            }
        }
    }
}
