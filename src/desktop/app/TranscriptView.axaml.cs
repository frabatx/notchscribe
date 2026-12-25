using Avalonia.Controls;

namespace Notchscribe.Desktop;

public partial class TranscriptView : UserControl
{
    TranscriptLine[] lines = [];
    string? message;
    public TranscriptView()
    {
        InitializeComponent();
        Search.TextChanged += (_, _) => Filter();
    }

    internal void SetSize(int points)
    {
        Results.FontSize = points;
        Smaller.IsEnabled = points > 11;
        Larger.IsEnabled = points < 16;
    }

    internal void Show(TranscriptLine[] content, string? info = null)
    {
        lines = content;
        message = info;
        Search.Text = "";
        Search.IsEnabled = lines.Length != 0;
        Filter();
    }

    void Filter()
    {
        var query = Search.Text?.Trim() ?? "";
        var rows = query.Length == 0 ? lines : lines.Where(line =>
            line.Name.Contains(query, StringComparison.OrdinalIgnoreCase) ||
            line.Text.Contains(query, StringComparison.OrdinalIgnoreCase)).ToArray();
        Results.ItemsSource = rows;
        if (rows.Length > 0) Results.ScrollIntoView(0);
        Status.Text = lines.Length == 0 ? "Read only" : $"{rows.Length} of {lines.Length} lines · Read only";
        Empty.IsVisible = rows.Length == 0;
        Empty.Text = message ?? "No matching lines";
    }
}
