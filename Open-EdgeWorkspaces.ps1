# Edgeのワークスペースをディスプレイ1とディスプレイ2へ配置します。
# 初回実行時にワークスペースを選択し、同じフォルダーの config.json に保存します。
# 選択し直す場合は config.json を削除してください。

$ErrorActionPreference = 'Stop'

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName UIAutomationClient
Add-Type -AssemblyName UIAutomationTypes

Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;

namespace EdgeWorkspacePlacement
{
    [StructLayout(LayoutKind.Sequential)]
    public struct Rect
    {
        public int Left;
        public int Top;
        public int Right;
        public int Bottom;
        public int Width { get { return Right - Left; } }
        public int Height { get { return Bottom - Top; } }
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Auto)]
    public struct MonitorInfoEx
    {
        public int Size;
        public Rect Monitor;
        public Rect Work;
        public uint Flags;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)]
        public string DeviceName;
    }

    public sealed class MonitorData
    {
        public string DeviceName;
        public Rect Monitor;
        public Rect Work;
    }

    public sealed class WindowData
    {
        public IntPtr Handle;
        public int ProcessId;
        public string ClassName;
        public string Title;
    }

    public static class Native
    {
        private delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);
        private delegate bool EnumMonitorsProc(IntPtr hMonitor, IntPtr hdc, ref Rect rect, IntPtr lParam);

        [DllImport("user32.dll")]
        private static extern bool EnumWindows(EnumWindowsProc callback, IntPtr lParam);

        [DllImport("user32.dll")]
        private static extern bool EnumDisplayMonitors(IntPtr hdc, IntPtr clip, EnumMonitorsProc callback, IntPtr lParam);

        [DllImport("user32.dll", CharSet = CharSet.Auto)]
        private static extern bool GetMonitorInfo(IntPtr hMonitor, ref MonitorInfoEx info);

        [DllImport("user32.dll")]
        private static extern bool IsWindowVisible(IntPtr hWnd);

        [DllImport("user32.dll", CharSet = CharSet.Auto)]
        private static extern int GetClassName(IntPtr hWnd, StringBuilder className, int maxCount);

        [DllImport("user32.dll", CharSet = CharSet.Auto)]
        private static extern int GetWindowText(IntPtr hWnd, StringBuilder text, int maxCount);

        [DllImport("user32.dll", CharSet = CharSet.Auto)]
        private static extern int GetWindowTextLength(IntPtr hWnd);

        [DllImport("user32.dll")]
        private static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint processId);

        [DllImport("user32.dll", EntryPoint = "GetWindowLongPtr")]
        private static extern IntPtr GetWindowLongPtr(IntPtr hWnd, int index);

        [DllImport("user32.dll")]
        public static extern IntPtr GetForegroundWindow();

        [DllImport("user32.dll")]
        public static extern bool GetWindowRect(IntPtr hWnd, out Rect rect);

        [DllImport("user32.dll")]
        private static extern bool IsZoomed(IntPtr hWnd);

        [DllImport("user32.dll")]
        private static extern bool IsIconic(IntPtr hWnd);

        [DllImport("user32.dll")]
        private static extern bool ShowWindow(IntPtr hWnd, int command);

        [DllImport("user32.dll")]
        private static extern bool SetWindowPos(
            IntPtr hWnd, IntPtr insertAfter, int x, int y, int width, int height, uint flags);

        [DllImport("user32.dll")]
        public static extern bool SetForegroundWindow(IntPtr hWnd);

        [DllImport("user32.dll")]
        private static extern bool SetProcessDpiAwarenessContext(IntPtr value);

        public static void EnablePerMonitorDpiAwareness()
        {
            try { SetProcessDpiAwarenessContext(new IntPtr(-4)); }
            catch { }
        }

        public static WindowData[] GetWindows()
        {
            var result = new List<WindowData>();
            EnumWindows(delegate(IntPtr hWnd, IntPtr lParam)
            {
                if (!IsWindowVisible(hWnd)) return true;

                long exStyle = GetWindowLongPtr(hWnd, -20).ToInt64();
                if ((exStyle & 0x00000080L) != 0) return true; // WS_EX_TOOLWINDOW

                var className = new StringBuilder(256);
                GetClassName(hWnd, className, className.Capacity);

                int titleLength = GetWindowTextLength(hWnd);
                var title = new StringBuilder(Math.Max(1, titleLength + 1));
                if (titleLength > 0) GetWindowText(hWnd, title, title.Capacity);

                uint processId;
                GetWindowThreadProcessId(hWnd, out processId);

                result.Add(new WindowData
                {
                    Handle = hWnd,
                    ProcessId = (int)processId,
                    ClassName = className.ToString(),
                    Title = title.ToString()
                });
                return true;
            }, IntPtr.Zero);
            return result.ToArray();
        }

        public static MonitorData[] GetMonitors()
        {
            var result = new List<MonitorData>();
            EnumDisplayMonitors(IntPtr.Zero, IntPtr.Zero,
                delegate(IntPtr hMonitor, IntPtr hdc, ref Rect rect, IntPtr lParam)
                {
                    var info = new MonitorInfoEx();
                    info.Size = Marshal.SizeOf(typeof(MonitorInfoEx));
                    if (GetMonitorInfo(hMonitor, ref info))
                    {
                        result.Add(new MonitorData
                        {
                            DeviceName = info.DeviceName,
                            Monitor = info.Monitor,
                            Work = info.Work
                        });
                    }
                    return true;
                }, IntPtr.Zero);
            return result.ToArray();
        }

        private static int Clamp(int value, int minimum, int maximum)
        {
            if (maximum < minimum) maximum = minimum;
            if (value < minimum) return minimum;
            if (value > maximum) return maximum;
            return value;
        }

        public static bool MoveWindowToMonitor(IntPtr hWnd, string deviceName)
        {
            MonitorData target = null;
            MonitorData current = null;
            MonitorData[] monitors = GetMonitors();

            foreach (MonitorData monitor in monitors)
            {
                if (string.Equals(monitor.DeviceName, deviceName, StringComparison.OrdinalIgnoreCase))
                    target = monitor;
            }
            if (target == null) return false;

            bool wasMaximized = IsZoomed(hWnd);
            bool wasMinimized = IsIconic(hWnd);
            if (wasMaximized || wasMinimized)
            {
                ShowWindow(hWnd, 9); // SW_RESTORE
                Thread.Sleep(200);
            }

            Rect rect;
            if (!GetWindowRect(hWnd, out rect)) return false;

            int centerX = rect.Left + Math.Max(1, rect.Width) / 2;
            int centerY = rect.Top + Math.Max(1, rect.Height) / 2;
            foreach (MonitorData monitor in monitors)
            {
                if (centerX >= monitor.Monitor.Left && centerX < monitor.Monitor.Right &&
                    centerY >= monitor.Monitor.Top && centerY < monitor.Monitor.Bottom)
                {
                    current = monitor;
                    break;
                }
            }
            if (current == null) current = target;

            int width = Math.Min(Math.Max(320, rect.Width), Math.Max(320, target.Work.Width));
            int height = Math.Min(Math.Max(240, rect.Height), Math.Max(240, target.Work.Height));
            int offsetX = rect.Left - current.Work.Left;
            int offsetY = rect.Top - current.Work.Top;
            int x = target.Work.Left + Clamp(offsetX, 0, Math.Max(0, target.Work.Width - width));
            int y = target.Work.Top + Clamp(offsetY, 0, Math.Max(0, target.Work.Height - height));

            const uint SWP_NOZORDER = 0x0004;
            const uint SWP_SHOWWINDOW = 0x0040;
            if (!SetWindowPos(hWnd, IntPtr.Zero, x, y, width, height,
                    SWP_NOZORDER | SWP_SHOWWINDOW))
                return false;

            Thread.Sleep(200);
            if (wasMaximized) ShowWindow(hWnd, 3); // SW_MAXIMIZE
            SetForegroundWindow(hWnd);
            return true;
        }
    }
    public sealed class WorkspaceData
    {
        public string Name;
        public string Id;
    }

    public static class LevelDbWorkspaceReader
    {
        private const string KeyPrefix = "edge_workspace-dt-";

        private sealed class Entry
        {
            public ulong Sequence;
            public byte Type;
            public byte[] Value;
        }

        private sealed class BlockHandle
        {
            public ulong Offset;
            public ulong Size;
        }

        public static WorkspaceData[] Read(string dbPath)
        {
            Dictionary<string, Entry> latest = new Dictionary<string, Entry>();
            HashSet<int> liveTables = null;
            HashSet<int> liveLogs = null;
            ReadManifest(dbPath, out liveTables, out liveLogs);

            string[] files = Directory.GetFiles(dbPath);
            foreach (string file in files)
            {
                string name = Path.GetFileName(file);
                string extension = Path.GetExtension(name).ToLowerInvariant();
                int number;
                bool hasNumber = TryParseFileNumber(name, out number);
                try
                {
                    if (extension == ".ldb" || extension == ".sst")
                    {
                        if (liveTables != null && liveTables.Count > 0 && hasNumber &&
                            !liveTables.Contains(number))
                            continue;
                        ReadTableFile(file, latest);
                    }
                    else if (extension == ".log")
                    {
                        if (liveLogs != null && liveLogs.Count > 0 && hasNumber &&
                            !liveLogs.Contains(number))
                            continue;
                        List<byte[]> payloads = ReadLogPayloads(ReadFileShared(file));
                        foreach (byte[] payload in payloads)
                            ReadWriteBatch(payload, latest);
                    }
                }
                catch
                {
                    // A single unreadable or obsolete file should not prevent
                    // reading workspace metadata from the remaining files.
                    continue;
                }
            }

            List<WorkspaceData> result = new List<WorkspaceData>();
            foreach (KeyValuePair<string, Entry> pair in latest)
            {
                if (pair.Value.Type != 1 || pair.Value.Value == null) continue;
                WorkspaceData workspace = ParseWorkspace(pair.Key, pair.Value.Value);
                if (workspace != null) result.Add(workspace);
            }
            return result.ToArray();
        }

        private static bool TryParseFileNumber(string name, out int number)
        {
            number = 0;
            string stem = Path.GetFileNameWithoutExtension(name);
            return int.TryParse(stem, out number);
        }

        private static byte[] ReadFileShared(string path)
        {
            using (FileStream stream = new FileStream(
                path, FileMode.Open, FileAccess.Read,
                FileShare.ReadWrite | FileShare.Delete))
            using (MemoryStream memory = new MemoryStream())
            {
                stream.CopyTo(memory);
                return memory.ToArray();
            }
        }

        private static void ReadManifest(
            string dbPath, out HashSet<int> liveTables, out HashSet<int> liveLogs)
        {
            liveTables = null;
            liveLogs = null;
            try
            {
                string currentPath = Path.Combine(dbPath, "CURRENT");
                if (!File.Exists(currentPath)) return;
                string manifestName = Encoding.UTF8.GetString(ReadFileShared(currentPath)).Trim();
                if (manifestName.Length == 0) return;
                string manifestPath = Path.Combine(dbPath, manifestName);
                if (!File.Exists(manifestPath)) return;

                HashSet<int> tables = new HashSet<int>();
                ulong logNumber = 0;
                ulong prevLogNumber = 0;
                List<byte[]> payloads = ReadLogPayloads(ReadFileShared(manifestPath));
                foreach (byte[] payload in payloads)
                {
                    int pos = 0;
                    while (pos < payload.Length)
                    {
                        ulong tag;
                        if (!TryReadVarint(payload, ref pos, out tag)) break;
                        if (tag == 1) // comparator
                        {
                            byte[] ignored;
                            if (!TryReadLengthPrefixed(payload, ref pos, out ignored)) break;
                        }
                        else if (tag == 2) // log number
                        {
                            if (!TryReadVarint(payload, ref pos, out logNumber)) break;
                        }
                        else if (tag == 3 || tag == 4) // next file / last sequence
                        {
                            ulong ignored;
                            if (!TryReadVarint(payload, ref pos, out ignored)) break;
                        }
                        else if (tag == 5) // compact pointer
                        {
                            ulong level;
                            byte[] ignored;
                            if (!TryReadVarint(payload, ref pos, out level)) break;
                            if (!TryReadLengthPrefixed(payload, ref pos, out ignored)) break;
                        }
                        else if (tag == 6) // deleted file
                        {
                            ulong level;
                            ulong number;
                            if (!TryReadVarint(payload, ref pos, out level)) break;
                            if (!TryReadVarint(payload, ref pos, out number)) break;
                            tables.Remove((int)number);
                        }
                        else if (tag == 7) // new file
                        {
                            ulong level;
                            ulong number;
                            ulong size;
                            byte[] smallest;
                            byte[] largest;
                            if (!TryReadVarint(payload, ref pos, out level)) break;
                            if (!TryReadVarint(payload, ref pos, out number)) break;
                            if (!TryReadVarint(payload, ref pos, out size)) break;
                            if (!TryReadLengthPrefixed(payload, ref pos, out smallest)) break;
                            if (!TryReadLengthPrefixed(payload, ref pos, out largest)) break;
                            tables.Add((int)number);
                        }
                        else if (tag == 9) // previous log number
                        {
                            if (!TryReadVarint(payload, ref pos, out prevLogNumber)) break;
                        }
                        else
                        {
                            break;
                        }
                    }
                }

                if (tables.Count > 0) liveTables = tables;
                if (logNumber > 0 || prevLogNumber > 0)
                {
                    liveLogs = new HashSet<int>();
                    foreach (string file in Directory.GetFiles(dbPath, "*.log"))
                    {
                        int number;
                        if (!TryParseFileNumber(Path.GetFileName(file), out number)) continue;
                        if ((logNumber > 0 && (ulong)number >= logNumber) ||
                            (prevLogNumber > 0 && (ulong)number == prevLogNumber))
                            liveLogs.Add(number);
                    }
                    if (liveLogs.Count == 0) liveLogs = null;
                }
            }
            catch
            {
                liveTables = null;
                liveLogs = null;
            }
        }

        private static List<byte[]> ReadLogPayloads(byte[] data)
        {
            List<byte[]> payloads = new List<byte[]>();
            MemoryStream fragmented = null;
            int offset = 0;
            while (offset + 7 <= data.Length)
            {
                int blockRemaining = 32768 - (offset % 32768);
                if (blockRemaining < 7)
                {
                    offset += blockRemaining;
                    continue;
                }
                int length = data[offset + 4] | (data[offset + 5] << 8);
                byte type = data[offset + 6];
                offset += 7;
                if (length < 0 || offset + length > data.Length) break;
                byte[] record = new byte[length];
                Array.Copy(data, offset, record, 0, length);
                offset += length;

                if (type == 1) // full
                {
                    payloads.Add(record);
                    fragmented = null;
                }
                else if (type == 2) // first
                {
                    fragmented = new MemoryStream();
                    fragmented.Write(record, 0, record.Length);
                }
                else if (type == 3) // middle
                {
                    if (fragmented != null)
                        fragmented.Write(record, 0, record.Length);
                }
                else if (type == 4) // last
                {
                    if (fragmented != null)
                    {
                        fragmented.Write(record, 0, record.Length);
                        payloads.Add(fragmented.ToArray());
                        fragmented = null;
                    }
                }
                else
                {
                    fragmented = null;
                }
            }
            return payloads;
        }

        private static void ReadWriteBatch(byte[] payload, Dictionary<string, Entry> latest)
        {
            if (payload.Length < 12) return;
            ulong sequence = BitConverter.ToUInt64(payload, 0);
            int pos = 12;
            while (pos < payload.Length)
            {
                byte type = payload[pos++];
                byte[] keyBytes;
                if (!TryReadLengthPrefixed(payload, ref pos, out keyBytes)) break;
                byte[] value = null;
                if (type == 1)
                {
                    if (!TryReadLengthPrefixed(payload, ref pos, out value)) break;
                }
                else if (type != 0)
                {
                    break;
                }

                string key = Encoding.UTF8.GetString(keyBytes);
                if (key.StartsWith(KeyPrefix, StringComparison.Ordinal))
                    AddEntry(latest, key, sequence, type, value);
                sequence++;
            }
        }

        private static void ReadTableFile(string path, Dictionary<string, Entry> latest)
        {
            byte[] data = ReadFileShared(path);
            if (data.Length < 48) return;
            int footerOffset = data.Length - 48;
            int pos = footerOffset;
            BlockHandle metaindex;
            BlockHandle index;
            if (!TryReadBlockHandle(data, ref pos, out metaindex)) return;
            if (!TryReadBlockHandle(data, ref pos, out index)) return;

            byte[] indexBlock = ReadBlock(data, index);
            if (indexBlock == null) return;
            List<KeyValuePair<byte[], byte[]>> indexEntries = ReadBlockEntries(indexBlock);
            foreach (KeyValuePair<byte[], byte[]> indexEntry in indexEntries)
            {
                int handlePos = 0;
                BlockHandle dataHandle;
                if (!TryReadBlockHandle(indexEntry.Value, ref handlePos, out dataHandle))
                    continue;
                byte[] block = ReadBlock(data, dataHandle);
                if (block == null) continue;
                List<KeyValuePair<byte[], byte[]>> entries = ReadBlockEntries(block);
                foreach (KeyValuePair<byte[], byte[]> entry in entries)
                {
                    byte[] internalKey = entry.Key;
                    if (internalKey.Length < 8) continue;
                    int userKeyLength = internalKey.Length - 8;
                    string userKey = Encoding.UTF8.GetString(internalKey, 0, userKeyLength);
                    if (!userKey.StartsWith(KeyPrefix, StringComparison.Ordinal)) continue;
                    ulong packed = BitConverter.ToUInt64(internalKey, userKeyLength);
                    ulong sequence = packed >> 8;
                    byte type = (byte)(packed & 0xff);
                    AddEntry(latest, userKey, sequence, type, entry.Value);
                }
            }
        }

        private static void AddEntry(
            Dictionary<string, Entry> latest, string key,
            ulong sequence, byte type, byte[] value)
        {
            Entry existing;
            if (!latest.TryGetValue(key, out existing) || sequence >= existing.Sequence)
            {
                latest[key] = new Entry
                {
                    Sequence = sequence,
                    Type = type,
                    Value = value
                };
            }
        }

        private static bool TryReadBlockHandle(byte[] data, ref int pos, out BlockHandle handle)
        {
            handle = null;
            ulong offset;
            ulong size;
            if (!TryReadVarint(data, ref pos, out offset)) return false;
            if (!TryReadVarint(data, ref pos, out size)) return false;
            handle = new BlockHandle { Offset = offset, Size = size };
            return true;
        }

        private static byte[] ReadBlock(byte[] data, BlockHandle handle)
        {
            if (handle.Offset > (ulong)data.Length || handle.Size > (ulong)data.Length)
                return null;
            int offset = (int)handle.Offset;
            int size = (int)handle.Size;
            if (offset + size + 5 > data.Length) return null;
            byte compression = data[offset + size];
            byte[] block = new byte[size];
            Array.Copy(data, offset, block, 0, size);
            if (compression == 0) return block;
            if (compression == 1) return SnappyDecompress(block);
            return null;
        }

        private static List<KeyValuePair<byte[], byte[]>> ReadBlockEntries(byte[] block)
        {
            List<KeyValuePair<byte[], byte[]>> entries =
                new List<KeyValuePair<byte[], byte[]>>();
            if (block.Length < 4) return entries;
            int restartCount = BitConverter.ToInt32(block, block.Length - 4);
            if (restartCount < 0) return entries;
            int entriesEnd = block.Length - ((restartCount + 1) * 4);
            if (entriesEnd < 0) return entries;

            int pos = 0;
            byte[] lastKey = new byte[0];
            while (pos < entriesEnd)
            {
                ulong shared;
                ulong nonShared;
                ulong valueLength;
                if (!TryReadVarint(block, ref pos, out shared)) break;
                if (!TryReadVarint(block, ref pos, out nonShared)) break;
                if (!TryReadVarint(block, ref pos, out valueLength)) break;
                if (shared > (ulong)lastKey.Length) break;
                if (pos + (long)nonShared + (long)valueLength > entriesEnd) break;

                byte[] key = new byte[(int)shared + (int)nonShared];
                Array.Copy(lastKey, 0, key, 0, (int)shared);
                Array.Copy(block, pos, key, (int)shared, (int)nonShared);
                pos += (int)nonShared;
                byte[] value = new byte[(int)valueLength];
                Array.Copy(block, pos, value, 0, (int)valueLength);
                pos += (int)valueLength;
                entries.Add(new KeyValuePair<byte[], byte[]>(key, value));
                lastKey = key;
            }
            return entries;
        }

        private static byte[] SnappyDecompress(byte[] input)
        {
            int pos = 0;
            ulong expectedLength;
            if (!TryReadVarint(input, ref pos, out expectedLength)) return null;
            if (expectedLength > 67108864UL) return null;
            List<byte> output = new List<byte>((int)expectedLength);

            while (pos < input.Length)
            {
                byte tag = input[pos++];
                int kind = tag & 0x03;
                if (kind == 0)
                {
                    int length = (tag >> 2) + 1;
                    if (length > 60)
                    {
                        int extraBytes = length - 60;
                        if (pos + extraBytes > input.Length) return null;
                        int stored = 0;
                        for (int i = 0; i < extraBytes; i++)
                            stored |= input[pos++] << (8 * i);
                        length = stored + 1;
                    }
                    if (pos + length > input.Length) return null;
                    for (int i = 0; i < length; i++)
                        output.Add(input[pos++]);
                }
                else
                {
                    int length;
                    int offset;
                    if (kind == 1)
                    {
                        if (pos >= input.Length) return null;
                        length = ((tag >> 2) & 0x07) + 4;
                        offset = ((tag >> 5) << 8) + input[pos++];
                    }
                    else if (kind == 2)
                    {
                        if (pos + 2 > input.Length) return null;
                        length = (tag >> 2) + 1;
                        offset = input[pos] | (input[pos + 1] << 8);
                        pos += 2;
                    }
                    else
                    {
                        if (pos + 4 > input.Length) return null;
                        length = (tag >> 2) + 1;
                        offset = BitConverter.ToInt32(input, pos);
                        pos += 4;
                    }
                    if (offset <= 0 || offset > output.Count) return null;
                    for (int i = 0; i < length; i++)
                        output.Add(output[output.Count - offset]);
                }
            }
            if ((ulong)output.Count != expectedLength) return null;
            return output.ToArray();
        }

        private static WorkspaceData ParseWorkspace(string key, byte[] value)
        {
            string uuidInKey = key.Substring(KeyPrefix.Length);
            Guid parsedGuid;
            if (!Guid.TryParse(uuidInKey, out parsedGuid)) return null;

            Dictionary<int, object> top = DecodeProtobuf(value);
            object subObject;
            if (!top.TryGetValue(2, out subObject)) return null;
            byte[] sub = subObject as byte[];
            if (sub == null) return null;

            Dictionary<int, object> inner = DecodeProtobuf(sub);
            if (inner.ContainsKey(5)) return null; // tab entry

            object uuidObject;
            if (!inner.TryGetValue(1, out uuidObject)) return null;
            byte[] uuidBytes = uuidObject as byte[];
            if (uuidBytes == null) return null;
            string embeddedUuid = Encoding.UTF8.GetString(uuidBytes);
            if (!string.Equals(embeddedUuid, uuidInKey, StringComparison.OrdinalIgnoreCase))
                return null;

            object nameSubObject;
            if (!inner.TryGetValue(4, out nameSubObject)) return null;
            byte[] nameSub = nameSubObject as byte[];
            if (nameSub == null) return null;
            Dictionary<int, object> nameFields = DecodeProtobuf(nameSub);
            object nameObject;
            if (!nameFields.TryGetValue(1, out nameObject)) return null;
            byte[] nameBytes = nameObject as byte[];
            if (nameBytes == null || nameBytes.Length == 0) return null;

            string name;
            try
            {
                name = new UTF8Encoding(false, true).GetString(nameBytes);
            }
            catch
            {
                return null;
            }
            return new WorkspaceData { Name = name, Id = embeddedUuid };
        }

        private static Dictionary<int, object> DecodeProtobuf(byte[] data)
        {
            Dictionary<int, object> fields = new Dictionary<int, object>();
            int pos = 0;
            while (pos < data.Length)
            {
                ulong tag;
                if (!TryReadVarint(data, ref pos, out tag)) break;
                int field = (int)(tag >> 3);
                int wire = (int)(tag & 0x07);
                if (wire == 0)
                {
                    ulong value;
                    if (!TryReadVarint(data, ref pos, out value)) break;
                    fields[field] = value;
                }
                else if (wire == 1)
                {
                    if (pos + 8 > data.Length) break;
                    byte[] value = new byte[8];
                    Array.Copy(data, pos, value, 0, 8);
                    pos += 8;
                    fields[field] = value;
                }
                else if (wire == 2)
                {
                    byte[] value;
                    if (!TryReadLengthPrefixed(data, ref pos, out value)) break;
                    fields[field] = value;
                }
                else if (wire == 5)
                {
                    if (pos + 4 > data.Length) break;
                    byte[] value = new byte[4];
                    Array.Copy(data, pos, value, 0, 4);
                    pos += 4;
                    fields[field] = value;
                }
                else
                {
                    break;
                }
            }
            return fields;
        }

        private static bool TryReadLengthPrefixed(
            byte[] data, ref int pos, out byte[] value)
        {
            value = null;
            ulong length;
            if (!TryReadVarint(data, ref pos, out length)) return false;
            if (length > (ulong)(data.Length - pos)) return false;
            value = new byte[(int)length];
            Array.Copy(data, pos, value, 0, (int)length);
            pos += (int)length;
            return true;
        }

        private static bool TryReadVarint(byte[] data, ref int pos, out ulong value)
        {
            value = 0;
            int shift = 0;
            while (pos < data.Length && shift <= 63)
            {
                byte current = data[pos++];
                value |= (ulong)(current & 0x7f) << shift;
                if ((current & 0x80) == 0) return true;
                shift += 7;
            }
            return false;
        }
    }

}
'@

[EdgeWorkspacePlacement.Native]::EnablePerMonitorDpiAwareness()

function Show-ErrorAndExit {
    param([string]$Message)
    [System.Windows.Forms.MessageBox]::Show(
        $Message,
        'Edgeワークスペース配置',
        [System.Windows.Forms.MessageBoxButtons]::OK,
        [System.Windows.Forms.MessageBoxIcon]::Error) | Out-Null
    exit 1
}

function Get-EdgePath {
    $candidates = @()
    foreach ($basePath in @(${env:ProgramFiles(x86)}, $env:ProgramFiles, $env:LOCALAPPDATA)) {
        if ($basePath) {
            $candidates += Join-Path $basePath 'Microsoft\Edge\Application\msedge.exe'
        }
    }
    foreach ($candidate in $candidates) {
        if ($candidate -and (Test-Path -LiteralPath $candidate)) {
            return $candidate
        }
    }
    return $null
}

function Read-TextFileShared {
    param([string]$Path)
    $stream = [System.IO.File]::Open(
        $Path,
        [System.IO.FileMode]::Open,
        [System.IO.FileAccess]::Read,
        [System.IO.FileShare]::ReadWrite)
    try {
        $reader = New-Object System.IO.StreamReader($stream, [System.Text.Encoding]::UTF8, $true)
        try {
            return $reader.ReadToEnd()
        }
        finally {
            $reader.Dispose()
        }
    }
    finally {
        $stream.Dispose()
    }
}

function Get-ObjectPropertyValue {
    param(
        [object]$Object,
        [string[]]$Names
    )
    if ($null -eq $Object) { return $null }
    foreach ($name in $Names) {
        $property = $Object.PSObject.Properties[$name]
        if ($null -ne $property -and $null -ne $property.Value -and
            [string]$property.Value -ne '') {
            return $property.Value
        }
    }
    return $null
}

function ConvertTo-ObjectArray {
    param([object]$Value)
    if ($null -eq $Value) { return @() }
    if ($Value -is [System.Array]) { return @($Value) }
    if ($Value -is [pscustomobject]) {
        $values = @()
        foreach ($property in $Value.PSObject.Properties) {
            if ($property.Value -is [pscustomobject]) {
                $values += $property.Value
            }
        }
        if ($values.Count -gt 0) { return $values }
    }
    return @($Value)
}

function Get-WorkspaceCandidatesFromJson {
    param(
        [object]$Json,
        [string]$ProfileDirectory
    )

    $containers = @($Json)
    foreach ($propertyName in @('data', 'result')) {
        $nested = Get-ObjectPropertyValue -Object $Json -Names @($propertyName)
        if ($null -ne $nested) { $containers += $nested }
    }

    $items = @()
    foreach ($container in $containers) {
        foreach ($propertyName in @('workspaces', 'workspaceList', 'items')) {
            $collection = Get-ObjectPropertyValue -Object $container -Names @($propertyName)
            if ($null -ne $collection) {
                $items += @(ConvertTo-ObjectArray -Value $collection)
            }
        }
    }
    if ($items.Count -eq 0 -and $Json -is [System.Array]) {
        $items = @($Json)
    }

    $candidates = @()
    foreach ($item in $items) {
        $name = Get-ObjectPropertyValue -Object $item -Names @(
            'name', 'workspaceName', 'displayName', 'title')
        $id = Get-ObjectPropertyValue -Object $item -Names @(
            'id', 'workspaceId', 'guid', 'workspaceGuid')
        if ($null -ne $name -and $null -ne $id) {
            $candidates += [pscustomobject]@{
                Name = [string]$name
                Id = [string]$id
                ProfileDirectory = $ProfileDirectory
            }
        }
    }
    return $candidates
}

function Get-AllWorkspaceRecords {

    $userDataPath = Join-Path $env:LOCALAPPDATA 'Microsoft\Edge\User Data'
    if (-not (Test-Path -LiteralPath $userDataPath)) {
        Show-ErrorAndExit "Edgeのユーザーデータフォルダーが見つかりません。`n$userDataPath"
    }

    $allRecords = @()
    $searchedFileCount = 0
    $profileDirectories = Get-ChildItem -LiteralPath $userDataPath -Directory -ErrorAction SilentlyContinue
    foreach ($profileDirectory in $profileDirectories) {
        $levelDbPath = Join-Path $profileDirectory.FullName 'Sync Data\LevelDB'
        if (Test-Path -LiteralPath $levelDbPath) {
            try {
                foreach ($workspace in @([EdgeWorkspacePlacement.LevelDbWorkspaceReader]::Read($levelDbPath))) {
                    $allRecords += [pscustomobject]@{
                        Name = [string]$workspace.Name
                        Id = [string]$workspace.Id
                        ProfileDirectory = $profileDirectory.Name
                    }
                }
            }
            catch {
                # Fall through to the older JSON locations below.
            }
        }

        $candidateFiles = @()
        $workspacesPath = Join-Path $profileDirectory.FullName 'Workspaces'
        if (Test-Path -LiteralPath $workspacesPath) {
            $candidateFiles += @(Get-ChildItem -LiteralPath $workspacesPath -File -Recurse `
                -ErrorAction SilentlyContinue | Where-Object {
                    $_.Name -in @('WorkspacesCache', 'Workspaces', 'workspaces.json') -or
                    $_.Name -like 'workspace_cache_*'
                })
        }
        $profileCachePath = Join-Path $profileDirectory.FullName 'WorkspacesCache'
        if (Test-Path -LiteralPath $profileCachePath) {
            $candidateFiles += Get-Item -LiteralPath $profileCachePath
        }

        foreach ($candidateFile in $candidateFiles) {
            $searchedFileCount++
            try {
                $json = Read-TextFileShared -Path $candidateFile.FullName | ConvertFrom-Json
            }
            catch {
                continue
            }
            $allRecords += @(Get-WorkspaceCandidatesFromJson `
                -Json $json -ProfileDirectory $profileDirectory.Name)
        }
    }

    $uniqueRecords = @()
    $seen = @{}
    foreach ($record in $allRecords) {
        $key = '{0}|{1}|{2}' -f $record.ProfileDirectory, $record.Id, $record.Name
        if (-not $seen.ContainsKey($key)) {
            $seen[$key] = $true
            $uniqueRecords += $record
        }
    }

    if ($uniqueRecords.Count -eq 0) {
        Show-ErrorAndExit "Edgeのワークスペースを読み取れませんでした。Sync Data\LevelDB と旧形式ファイル（$searchedFileCount 件）から、名前とIDの組を読み取れませんでした。Diagnose.bat を実行し、結果を教えてください。"
    }
    return @($uniqueRecords | Sort-Object ProfileDirectory, Name)
}

function Resolve-ConfiguredWorkspace {
    param(
        [object[]]$Records,
        [object]$Configured
    )
    if ($null -eq $Configured) { return $null }
    $matches = @($Records | Where-Object {
        $_.Id -eq [string]$Configured.Id -and
        $_.ProfileDirectory -eq [string]$Configured.ProfileDirectory
    })
    if ($matches.Count -eq 1) { return $matches[0] }
    $matches = @($Records | Where-Object {
        $_.Name -eq [string]$Configured.Name -and
        $_.ProfileDirectory -eq [string]$Configured.ProfileDirectory
    })
    if ($matches.Count -eq 1) { return $matches[0] }
    return $null
}

function Show-WorkspaceSelection {
    param([object[]]$Records)

    $form = New-Object System.Windows.Forms.Form
    $form.Text = 'Edgeワークスペース配置'
    $form.ClientSize = New-Object System.Drawing.Size(420, 190)
    $form.StartPosition = 'CenterScreen'
    $form.FormBorderStyle = 'FixedDialog'
    $form.MaximizeBox = $false
    $form.MinimizeBox = $false

    $description = New-Object System.Windows.Forms.Label
    $description.Text = '各ディスプレイに配置するワークスペースを選んでください。'
    $description.Location = New-Object System.Drawing.Point(16, 14)
    $description.Size = New-Object System.Drawing.Size(388, 20)
    $form.Controls.Add($description)

    $combos = @()
    foreach ($index in 0, 1) {
        $label = New-Object System.Windows.Forms.Label
        $label.Text = 'ディスプレイ{0}' -f ($index + 1)
        $label.Location = New-Object System.Drawing.Point(16, (52 + $index * 40))
        $label.Size = New-Object System.Drawing.Size(90, 20)
        $form.Controls.Add($label)

        $combo = New-Object System.Windows.Forms.ComboBox
        $combo.Location = New-Object System.Drawing.Point(112, (48 + $index * 40))
        $combo.Size = New-Object System.Drawing.Size(292, 24)
        $combo.DropDownStyle = 'DropDownList'
        foreach ($record in $Records) {
            [void]$combo.Items.Add(('{0}  ({1})' -f $record.Name, $record.ProfileDirectory))
        }
        if ($Records.Count -gt $index) {
            $combo.SelectedIndex = $index
        }
        elseif ($Records.Count -gt 0) {
            $combo.SelectedIndex = 0
        }
        $form.Controls.Add($combo)
        $combos += $combo
    }

    $okButton = New-Object System.Windows.Forms.Button
    $okButton.Text = 'OK'
    $okButton.Location = New-Object System.Drawing.Point(228, 142)
    $okButton.Size = New-Object System.Drawing.Size(84, 28)
    $okButton.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $form.Controls.Add($okButton)
    $form.AcceptButton = $okButton

    $cancelButton = New-Object System.Windows.Forms.Button
    $cancelButton.Text = 'キャンセル'
    $cancelButton.Location = New-Object System.Drawing.Point(320, 142)
    $cancelButton.Size = New-Object System.Drawing.Size(84, 28)
    $cancelButton.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $form.Controls.Add($cancelButton)
    $form.CancelButton = $cancelButton

    $updateOkButton = {
        $okButton.Enabled = ($combos[0].SelectedIndex -ge 0 -and
            $combos[1].SelectedIndex -ge 0 -and
            $combos[0].SelectedIndex -ne $combos[1].SelectedIndex)
    }
    $combos[0].Add_SelectedIndexChanged($updateOkButton)
    $combos[1].Add_SelectedIndexChanged($updateOkButton)
    & $updateOkButton

    if ($form.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) {
        return $null
    }
    return @($Records[$combos[0].SelectedIndex], $Records[$combos[1].SelectedIndex])
}

function Get-ConfiguredWorkspaces {
    param([object[]]$Records)

    $configPath = Join-Path $PSScriptRoot 'config.json'
    if (Test-Path -LiteralPath $configPath) {
        try {
            $config = Read-TextFileShared -Path $configPath | ConvertFrom-Json
            $workspace1 = Resolve-ConfiguredWorkspace -Records $Records -Configured $config.Display1
            $workspace2 = Resolve-ConfiguredWorkspace -Records $Records -Configured $config.Display2
            if ($null -ne $workspace1 -and $null -ne $workspace2 -and
                $workspace1.Id -ne $workspace2.Id) {
                return @($workspace1, $workspace2)
            }
        }
        catch {
            # 設定を読み取れない場合は選択画面を出します。
        }
    }

    $selected = Show-WorkspaceSelection -Records $Records
    if ($null -eq $selected) {
        exit 0
    }

    $config = [ordered]@{
        Display1 = [ordered]@{
            Name = $selected[0].Name
            Id = $selected[0].Id
            ProfileDirectory = $selected[0].ProfileDirectory
        }
        Display2 = [ordered]@{
            Name = $selected[1].Name
            Id = $selected[1].Id
            ProfileDirectory = $selected[1].ProfileDirectory
        }
    }
    $json = $config | ConvertTo-Json -Depth 4
    [System.IO.File]::WriteAllText(
        $configPath, $json, (New-Object System.Text.UTF8Encoding($false)))
    return $selected
}

function Get-EdgeWindows {
    $result = @()
    foreach ($window in [EdgeWorkspacePlacement.Native]::GetWindows()) {
        if ($window.ClassName -ne 'Chrome_WidgetWin_1') { continue }
        try {
            $process = Get-Process -Id $window.ProcessId -ErrorAction Stop
            if ($process.ProcessName -eq 'msedge') {
                $result += $window
            }
        }
        catch {
            continue
        }
    }
    return $result
}

function Test-WindowShowsWorkspace {
    param(
        [IntPtr]$Handle,
        [string]$WorkspaceName,
        [string]$WorkspaceId = ''
    )

    try {
        $windowRect = New-Object EdgeWorkspacePlacement.Rect
        if (-not [EdgeWorkspacePlacement.Native]::GetWindowRect($Handle, [ref]$windowRect)) {
            return $false
        }

        $root = [System.Windows.Automation.AutomationElement]::FromHandle($Handle)
        if ($null -eq $root) { return $false }

        $walker = [System.Windows.Automation.TreeWalker]::ControlViewWalker
        $queue = New-Object 'System.Collections.Generic.Queue[object]'
        $queue.Enqueue([pscustomobject]@{ Element = $root; Depth = 0 })
        $visited = 0

        while ($queue.Count -gt 0 -and $visited -lt 6000) {
            $item = $queue.Dequeue()
            $element = $item.Element
            $visited++

            try {
                $current = $element.Current
                $rect = $current.BoundingRectangle
                $isNearTopLeft = $false
                if (-not $rect.IsEmpty -and
                    -not [double]::IsInfinity($rect.Left) -and
                    -not [double]::IsInfinity($rect.Top)) {
                    $isNearTopLeft =
                        $rect.Left -ge ($windowRect.Left - 10) -and
                        $rect.Left -le ($windowRect.Left + 560) -and
                        $rect.Top -ge ($windowRect.Top - 10) -and
                        $rect.Top -le ($windowRect.Top + 150)
                }

                $isWorkspaceLabelType =
                    $current.ControlType -eq [System.Windows.Automation.ControlType]::Button -or
                    $current.ControlType -eq [System.Windows.Automation.ControlType]::SplitButton -or
                    $current.ControlType -eq [System.Windows.Automation.ControlType]::MenuItem -or
                    $current.ControlType -eq [System.Windows.Automation.ControlType]::Text -or
                    $current.ControlType -eq [System.Windows.Automation.ControlType]::Custom -or
                    $current.ControlType -eq [System.Windows.Automation.ControlType]::TabItem -or
                    $current.ControlType -eq [System.Windows.Automation.ControlType]::Hyperlink -or
                    $current.ControlType -eq [System.Windows.Automation.ControlType]::Image
                if ($item.Depth -gt 0 -and $isNearTopLeft -and $isWorkspaceLabelType) {
                    $name = [string]$current.Name
                    $helpText = [string]$current.HelpText
                    $automationId = [string]$current.AutomationId
                    if ($name.Contains($WorkspaceName) -or
                        $helpText.Contains($WorkspaceName) -or
                        ($WorkspaceId -and $automationId.Contains($WorkspaceId))) {
                        return $true
                    }
                }

                if ($item.Depth -ge 10) { continue }

                # ページ本文まで深く探さないよう、ウィンドウ上部から大きく外れた枝は省きます。
                if ($item.Depth -gt 1 -and -not $rect.IsEmpty -and
                    -not [double]::IsInfinity($rect.Top) -and
                    $rect.Top -gt ($windowRect.Top + 170)) {
                    continue
                }

                $child = $walker.GetFirstChild($element)
                while ($null -ne $child) {
                    $queue.Enqueue([pscustomobject]@{
                        Element = $child
                        Depth = $item.Depth + 1
                    })
                    $child = $walker.GetNextSibling($child)
                }
            }
            catch {
                continue
            }
        }
    }
    catch {
        return $false
    }
    return $false
}

$script:PlacedHandles = @{}
$script:LogPath = Join-Path $PSScriptRoot 'Placement-Log.txt'

function Write-PlacementLog {
    param([string]$Message)
    try {
        $line = '{0} {1}' -f (Get-Date -Format 'HH:mm:ss.fff'), $Message
        Add-Content -LiteralPath $script:LogPath -Value $line -Encoding UTF8
    }
    catch { }
}

function Get-IdentifiedWindows {
    param(
        [object[]]$Windows,
        [object]$Workspace
    )
    $identified = @()
    foreach ($window in $Windows) {
        if (Test-WindowShowsWorkspace -Handle $window.Handle `
                -WorkspaceName $Workspace.Name -WorkspaceId $Workspace.Id) {
            $identified += $window
        }
    }
    return $identified
}

function Wait-WorkspaceChoice {
    param(
        [object]$Workspace,
        [hashtable]$BeforeHandles,
        [IntPtr]$BeforeForeground,
        [int]$TimeoutSeconds,
        [IntPtr]$CreatedHandle = [IntPtr]::Zero,
        [switch]$RequireIdentified
    )

    $startedAt = Get-Date
    $deadline = $startedAt.AddSeconds($TimeoutSeconds)
    $lastState = ''
    $stableNewHandle = [IntPtr]::Zero
    $stableSince = $null

    while ((Get-Date) -lt $deadline) {
        Start-Sleep -Milliseconds 250
        $windows = @(Get-EdgeWindows)
        $elapsed = ((Get-Date) - $startedAt).TotalSeconds
        $foreground = [EdgeWorkspacePlacement.Native]::GetForegroundWindow()
        $identified = @(Get-IdentifiedWindows -Windows $windows -Workspace $Workspace)
        $notPlacedIdentified = @($identified | Where-Object {
            -not $script:PlacedHandles.ContainsKey([string]$_.Handle)
        })
        $newWindows = @($windows | Where-Object {
            -not $BeforeHandles.ContainsKey([string]$_.Handle) -and
            -not $script:PlacedHandles.ContainsKey([string]$_.Handle)
        })
        $unplaced = @($windows | Where-Object {
            -not $script:PlacedHandles.ContainsKey([string]$_.Handle)
        })

        $state = 'windows={0} identified={1} new={2} foreground={3}' -f `
            $windows.Count, $identified.Count, $newWindows.Count, $foreground
        if ($state -ne $lastState) {
            Write-PlacementLog ("  {0:N1}s {1}" -f $elapsed, $state)
            $lastState = $state
        }

        if ($notPlacedIdentified.Count -gt 0) {
            $foregroundMatch = @($notPlacedIdentified | Where-Object {
                $_.Handle -eq $foreground
            })
            if ($foregroundMatch.Count -gt 0) { return $foregroundMatch[0] }
            return $notPlacedIdentified[0]
        }

        if ($RequireIdentified) {
            continue
        }

        if ($elapsed -ge 3 -and $newWindows.Count -eq 1) {
            if ($stableNewHandle -eq $newWindows[0].Handle) {
                if (((Get-Date) - $stableSince).TotalMilliseconds -ge 750) {
                    return $newWindows[0]
                }
            }
            else {
                $stableNewHandle = $newWindows[0].Handle
                $stableSince = Get-Date
            }
            continue
        }

        if ($elapsed -ge 3 -and $foreground -ne $BeforeForeground) {
            $foregroundWindow = @($unplaced | Where-Object {
                $_.Handle -eq $foreground
            })
            if ($foregroundWindow.Count -eq 1) { return $foregroundWindow[0] }
        }

        if ($elapsed -ge 6 -and $unplaced.Count -eq 1) {
            return $unplaced[0]
        }
    }
    return $null
}

function Start-EdgeWorkspace {
    param(
        [string]$EdgePath,
        [object]$Workspace
    )
    $profileArgument = '--profile-directory={0}' -f $Workspace.ProfileDirectory
    if ($Workspace.ProfileDirectory.Contains(' ')) {
        $profileArgument = '--profile-directory="{0}"' -f $Workspace.ProfileDirectory
    }
    $arguments = '{0} --launch-workspace={1}' -f $profileArgument, $Workspace.Id
    Write-PlacementLog "起動: msedge.exe $arguments"
    Start-Process -FilePath $EdgePath -ArgumentList $arguments | Out-Null
}


function Start-EdgeNormally {
    param(
        [string]$EdgePath,
        [object]$Workspace
    )
    $profileArgument = '--profile-directory={0}' -f $Workspace.ProfileDirectory
    if ($Workspace.ProfileDirectory.Contains(' ')) {
        $profileArgument = '--profile-directory="{0}"' -f $Workspace.ProfileDirectory
    }
    Write-PlacementLog "  Edgeを通常起動します: msedge.exe $profileArgument"
    Start-Process -FilePath $EdgePath -ArgumentList $profileArgument | Out-Null
    $deadline = (Get-Date).AddSeconds(15)
    while ((Get-Date) -lt $deadline) {
        Start-Sleep -Milliseconds 500
        if (@(Get-EdgeWindows).Count -ge 1) {
            # 復元が終わるまで待ちます。閉じた状態でワークスペースを
            # 指定しても、前回のワークスペースが復元されるためです。
            Start-Sleep -Seconds 3
            return
        }
    }
}

function Open-AndPlaceWorkspace {
    param(
        [string]$EdgePath,
        [object]$Workspace,
        [int]$DisplayNumber
    )

    Write-PlacementLog "「$($Workspace.Name)」をディスプレイ${DisplayNumber}へ配置します（プロファイル: $($Workspace.ProfileDirectory)）。"
    $beforeWindows = @(Get-EdgeWindows)
    $beforeHandles = @{}
    foreach ($window in $beforeWindows) {
        $beforeHandles[[string]$window.Handle] = $true
    }
    $beforeForeground = [EdgeWorkspacePlacement.Native]::GetForegroundWindow()
    Write-PlacementLog "  開始時のEdgeウィンドウ: $($beforeWindows.Count) 件"

    $identified = @(Get-IdentifiedWindows -Windows $beforeWindows -Workspace $Workspace)
    $chosen = @($identified | Where-Object {
        -not $script:PlacedHandles.ContainsKey([string]$_.Handle)
    }) | Select-Object -First 1
    if ($null -ne $chosen) {
        Start-Sleep -Milliseconds 1500
        if (-not (Test-WindowShowsWorkspace -Handle $chosen.Handle -WorkspaceName $Workspace.Name -WorkspaceId $Workspace.Id)) {
            $chosen = $null
        }
    }

    if ($null -eq $chosen -and $beforeWindows.Count -eq 0) {
        Start-EdgeNormally -EdgePath $EdgePath -Workspace $Workspace
        $currentWindows = @(Get-EdgeWindows)
        $chosen = @($currentWindows | Where-Object {
            Test-WindowShowsWorkspace -Handle $_.Handle -WorkspaceName $Workspace.Name -WorkspaceId $Workspace.Id
        }) | Select-Object -First 1
        if ($null -ne $chosen) {
            Start-Sleep -Milliseconds 1500
            if (-not (Test-WindowShowsWorkspace -Handle $chosen.Handle -WorkspaceName $Workspace.Name -WorkspaceId $Workspace.Id)) {
                $chosen = $null
            }
        }
        $beforeHandles = @{}
        foreach ($window in $currentWindows) {
            $beforeHandles[[string]$window.Handle] = $true
        }
        $beforeForeground = [EdgeWorkspacePlacement.Native]::GetForegroundWindow()
    }

    if ($null -eq $chosen) {
        # Edgeが開いている状態で指定すると、新しいウィンドウで開きます。
        Start-EdgeWorkspace -EdgePath $EdgePath -Workspace $Workspace
        $chosen = Wait-WorkspaceChoice -Workspace $Workspace `
            -BeforeHandles $beforeHandles -BeforeForeground $beforeForeground `
            -TimeoutSeconds 12 -RequireIdentified
    }

    if ($null -eq $chosen) {
        Write-PlacementLog "「$($Workspace.Name)」のウィンドウを特定できませんでした。"
        Show-ErrorAndExit "ワークスペース「$($Workspace.Name)」のウィンドウを特定できませんでした。同じフォルダーの Placement-Log.txt の内容を教えてください。"
    }

    $deviceName = '\\.\DISPLAY{0}' -f $DisplayNumber
    $moved = [EdgeWorkspacePlacement.Native]::MoveWindowToMonitor($chosen.Handle, $deviceName)
    if (-not $moved) {
        Write-PlacementLog "「$($Workspace.Name)」をディスプレイ${DisplayNumber}へ移動できませんでした。"
        Show-ErrorAndExit "「$($Workspace.Name)」をディスプレイ${DisplayNumber}へ移動できませんでした。Windowsのディスプレイ設定で番号を確認してください。"
    }

    Write-PlacementLog "「$($Workspace.Name)」をディスプレイ${DisplayNumber}へ配置しました。"
    $script:PlacedHandles[[string]$chosen.Handle] = $true
}

try {
    Set-Content -LiteralPath $script:LogPath -Value 'Edgeワークスペース配置ログ' -Encoding UTF8
    $edgePath = Get-EdgePath
    if (-not $edgePath) {
        Show-ErrorAndExit 'Microsoft Edge（msedge.exe）が見つかりません。'
    }

    $records = @(Get-AllWorkspaceRecords)
    $workspaces = @(Get-ConfiguredWorkspaces -Records $records)
    $workspace1 = $workspaces[0]
    $workspace2 = $workspaces[1]

    Open-AndPlaceWorkspace -EdgePath $edgePath -Workspace $workspace1 -DisplayNumber 1
    Start-Sleep -Milliseconds 500
    Open-AndPlaceWorkspace -EdgePath $edgePath -Workspace $workspace2 -DisplayNumber 2
}
catch {
    Show-ErrorAndExit ("処理中にエラーが発生しました。`n" + $_.Exception.Message)
}
