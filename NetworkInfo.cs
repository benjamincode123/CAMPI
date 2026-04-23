using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;

namespace CampiStream;

internal static class NetworkInfo
{
    public static IReadOnlyList<string> GetLanAddresses()
    {
        var list = new List<string>();
        try
        {
            foreach (var nic in NetworkInterface.GetAllNetworkInterfaces())
            {
                if (nic.OperationalStatus != OperationalStatus.Up) continue;
                if (nic.NetworkInterfaceType == NetworkInterfaceType.Loopback) continue;

                foreach (var addr in nic.GetIPProperties().UnicastAddresses)
                {
                    if (addr.Address.AddressFamily != AddressFamily.InterNetwork) continue;
                    if (IPAddress.IsLoopback(addr.Address)) continue;
                    list.Add(addr.Address.ToString());
                }
            }
        }
        catch
        {
            // best-effort only
        }

        if (list.Count == 0) list.Add("<your-pi-ip>");
        return list;
    }
}
