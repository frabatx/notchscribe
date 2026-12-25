using Avalonia.Controls;
using Avalonia.Interactivity;
using Avalonia.Layout;

namespace Notchscribe.Desktop;

public partial class PeopleView : UserControl
{
    internal string[] Names = ["Giulia Bianchi", "Marco Verdi"];
    internal event Action? Changed;
    public PeopleView() { InitializeComponent(); RenderRows(); }
    void Reset(object? sender, RoutedEventArgs e) { Names = ["Giulia Bianchi", "Marco Verdi"]; RenderRows(); }
    void RenderRows()
    {
        Rows.Children.Clear();
        int n = Names.Count(x => x.Length > 0);
        Count.Text = n == 1 ? "1 voice in the library" : $"{n} voices in the library";
        if (n == 0) Rows.Children.Add(new TextBlock { Text = "No voices in the demo library." });
        for (int i = 0; i < Names.Length; i++)
        {
            int index = i;
            if (Names[i].Length == 0) continue;
            var grid = new Grid { ColumnDefinitions = new("*,Auto,Auto"), ColumnSpacing = 6 };
            var row = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Spacing = 2 };
            row.Children.Add(new TextBlock { Text = Names[i], TextTrimming = Avalonia.Media.TextTrimming.CharacterEllipsis });
            var detail = new TextBlock { Text = i == 0 ? "4 calls · 32 min of speech" : "2 calls · 17 min of speech" };
            detail.Classes.Add("small");
            row.Children.Add(detail);
            var rename = new Button { Content = "Rename", VerticalAlignment = VerticalAlignment.Center };
            var forget = new Button { Content = "Forget", VerticalAlignment = VerticalAlignment.Center };
            var editor = new TextBox { Text = Names[i], MaxLength = 26, IsVisible = false };
            Grid.SetColumn(rename, 1); Grid.SetColumn(forget, 2);
            rename.Click += (_, _) =>
            {
                if (editor.IsVisible)
                {
                    if (!string.IsNullOrWhiteSpace(editor.Text)) Names[index] = editor.Text.Trim();
                    RenderRows(); return;
                }
                editor.IsVisible = true; row.IsVisible = false; editor.Focus(); editor.SelectAll();
                rename.Content = "Save"; forget.Content = "Cancel";
            };
            forget.Click += (_, _) => { if (!editor.IsVisible) Names[index] = ""; RenderRows(); };
            grid.Children.Add(row); grid.Children.Add(editor); grid.Children.Add(rename); grid.Children.Add(forget);
            Rows.Children.Add(grid);
        }
        Changed?.Invoke();
    }
}
