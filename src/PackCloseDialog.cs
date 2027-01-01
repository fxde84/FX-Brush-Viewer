using System;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Markup;

namespace BrushViewer
{
    internal sealed class PackCloseDialog
    {
        private readonly Window window;
        private readonly BrushPack pack;
        private readonly Button save, discard;
        private readonly TextBlock result;
        private CancellationTokenSource writing;

        internal PackCloseDialog(Window owner, BrushPack pack)
        {
            this.pack = pack;
            using (var stream = typeof(PackCloseDialog).Assembly.GetManifestResourceStream("BrushViewer.PackCloseDialog.xaml"))
                window = (Window)XamlReader.Load(stream);
            window.Owner = owner;
            window.Icon = owner.Icon;
            window.Language = owner.Language;
            window.Resources.MergedDictionaries.Add(owner.Resources);
            window.SourceInitialized += delegate { AtelierTheme.UpdateNativeTitleBar(window); };
            ((TextBlock)window.FindName("Project")).Text = pack.Name + " · " + AppText.TipCount(pack.Items.Count);
            result = (TextBlock)window.FindName("Result");
            save = (Button)window.FindName("Save");
            discard = (Button)window.FindName("Discard");
            discard.Click += delegate { window.DialogResult = true; };
            save.Click += async delegate
            {
                bool overwrite;
                string path = PackWindow.ChooseProjectDestination(window, pack, out overwrite);
                if (path != null) await Save(path, overwrite);
            };
            window.Closing += delegate(object sender, System.ComponentModel.CancelEventArgs e)
            {
                if (writing != null) e.Cancel = true;
            };
            ((Button)window.FindName("Cancel")).Click += delegate
            {
                if (writing != null) writing.Cancel();
                else window.DialogResult = false;
            };
        }

        internal bool ShowDialog() { return window.ShowDialog() == true; }

        private async Task Save(string path, bool overwrite)
        {
            save.IsEnabled = discard.IsEnabled = false;
            result.Visibility = Visibility.Visible;
            result.Text = AppText.Get("ProjectSaving");
            var cancel = writing = new CancellationTokenSource();
            try
            {
                var project = new PackProject(pack);
                await Task.Run(() => project.Save(path, overwrite, cancel.Token, null));
                pack.MarkSaved(path);
            }
            catch (OperationCanceledException) { result.Text = AppText.Get("OperationCanceled"); return; }
            catch (Exception ex) { result.Text = AppText.Get("PackSaveFailed", ex.GetBaseException().Message); return; }
            finally
            {
                writing.Dispose();
                writing = null;
                save.IsEnabled = discard.IsEnabled = true;
            }
            window.DialogResult = true;
        }
    }
}
