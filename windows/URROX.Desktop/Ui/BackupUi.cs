using System.Windows;
using Microsoft.Win32;
using Urrox.Services;

namespace Urrox.Ui;

/// <summary>اختيار/حفظ ملف النسخة الاحتياطية</summary>
public static class BackupUi
{
    /// <summary>نسخة تنتظر الدخول (من شاشة الدخول): ترجع بعد ما يفتح الحساب</summary>
    public static BackupFile Pending;

    public static BackupFile Pick(Window owner)
    {
        var d = new OpenFileDialog { Title = "اختر ملف النسخة الاحتياطية", Filter = "نسخة URROX (*.json)|*.json|كل الملفات|*.*" };
        if (d.ShowDialog(owner) != true) return null;
        BackupFile b = null;
        try { b = Backup.Read(File.ReadAllText(d.FileName)); } catch { }
        if (b == null) MessageBox.Show(owner, "هذا الملف مو نسخة احتياطية من URROX", "URROX", MessageBoxButton.OK, MessageBoxImage.Warning);
        return b;
    }

    public static void Save(Window owner, bool withAccount)
    {
        var d = new SaveFileDialog { Title = "حفظ النسخة الاحتياطية", FileName = Backup.FileName, Filter = "نسخة URROX (*.json)|*.json", DefaultExt = ".json" };
        if (d.ShowDialog(owner) != true) return;
        try
        {
            File.WriteAllText(d.FileName, Backup.Export(withAccount));
            MessageBox.Show(owner, "انحفظت النسخة:\n" + d.FileName + "\n\nتقدر ترجعها على الويندوز أو الآيفون أو الأندرويد.", "URROX");
        }
        catch (Exception e) { MessageBox.Show(owner, "ما قدر يحفظ الملف: " + e.Message, "URROX"); }
    }

    /// <summary>يسأل ويدمج النسخة مع السجل الحالي</summary>
    public static void Restore(Window owner, BackupFile b, bool ask = true)
    {
        if (b == null) return;
        if (ask && MessageBox.Show(owner, $"نسخة {b.Created:yyyy/MM/dd h:mm tt} · {b.History.Count} عنصر بالسجل · {b.Favs.Count} بالمفضلة\n\nتندمج مع سجلك الحالي (ما ينحذف شي).",
                "استرجاع النسخة الاحتياطية؟", MessageBoxButton.OKCancel) != MessageBoxResult.OK) return;
        var n = Backup.Apply(b);
        MessageBox.Show(owner, n > 0 ? $"انضاف {n} عنصر لسجلك" : "سجلك فيه كل اللي بالنسخة", "URROX");
    }
}
