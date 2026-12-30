using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.ApplicationLifetimes;
using Avalonia.Interactivity;
using Avalonia.Media;
using Avalonia.Media.Imaging;
using Avalonia.Styling;
using Avalonia.Threading;
using Avalonia.VisualTree;

namespace Notchscribe.Desktop;

// Render the same controls used by the desktop demo, with synthetic content.
internal static class PreviewExport
{
    private sealed class PendingPicker : PreviewDevice
    {
        internal override void Send(Request command, int token = 0, string value = "") { }
    }

    private static void RenderAppIcon(string directory)
    {
        var folder = Directory.CreateDirectory(Path.Combine(directory, "Studio.iconset"));
        foreach (var size in new[] { 16, 32, 128, 256, 512 })
            foreach (var scale in new[] { 1, 2 })
            {
                var n = size * scale;
                using var image = new RenderTargetBitmap(new PixelSize(n, n));
                using (var dc = image.CreateDrawingContext())
                using (dc.PushTransform(Matrix.CreateScale(n / 100.0, n / 100.0)))
                {
                    var gradient = new LinearGradientBrush
                    {
                        StartPoint = new(0, 0, RelativeUnit.Relative),
                        EndPoint = new(1, 1, RelativeUnit.Relative),
                        GradientStops = [new GradientStop(Color.Parse("#31ACFF"),0),
                                     new GradientStop(Color.Parse("#5146E4"),1)]
                    };
                    dc.DrawRectangle(gradient, null, new Rect(8, 8, 84, 84), 20, 20);
                    var pen = new Pen(Brushes.White, 5.6, lineCap: PenLineCap.Round);
                    double[] heights = [6, 14, 24, 10, 19, 6];
                    for (int i = 0; i < heights.Length; i++)
                    {
                        double x = 22.5 + 11 * i;
                        dc.DrawLine(pen, new Point(x, 50 - heights[i]), new Point(x, 50 + heights[i]));
                    }
                }
                var suffix = scale == 1 ? "" : "@2x";
                image.Save(Path.Combine(folder.FullName, $"icon_{size}x{size}{suffix}.png"), PngBitmapEncoderOptions.Default);
            }
    }

    internal static void Run(IClassicDesktopStyleApplicationLifetime desktop, string directory)
    {
        Directory.CreateDirectory(directory);
        var left = new PanelView { Width = Anchor.Width, Height = 620 };
        var right = new PanelView { Width = Anchor.Width, Height = 620 };
        var canvas = new Grid { Width = 1084, Height = 718, ColumnDefinitions = new("*,*"), ColumnSpacing = 28, Margin = new(0) };
        var background = new LinearGradientBrush
        {
            StartPoint = new(0, 0, RelativeUnit.Relative),
            EndPoint = new(1, 1, RelativeUnit.Relative),
            GradientStops = [ new GradientStop(Color.Parse("#ABC6E9"),0),
                new GradientStop(Color.Parse("#D9D4F1"),.56), new GradientStop(Color.Parse("#F5D6D1"),1) ]
        };
        canvas.Background = background;
        foreach (var panel in new[] { left, right })
        {
            var border = new Border
            {
                Child = new ThemeVariantScope { Child = panel, RequestedThemeVariant = panel == left ? ThemeVariant.Dark : ThemeVariant.Light },
                Width = Anchor.Width,
                Height = 620,
                BoxShadow = BoxShadows.Parse("0 9 20 0 #30232851"),
                CornerRadius = new(10),
                HorizontalAlignment = panel == left ? Avalonia.Layout.HorizontalAlignment.Right : Avalonia.Layout.HorizontalAlignment.Left
            };
            Grid.SetColumn(border, panel == left ? 0 : 1);
            canvas.Children.Add(border);
        }
        var host = new Window
        {
            Width = 1084,
            Height = 718,
            Opacity = 0,
            ShowActivated = false,
            ShowInTaskbar = false,
            WindowDecorations = WindowDecorations.None,
            Content = canvas
        };
        desktop.MainWindow = host;
        host.Opened += async (_, _) =>
        {
            try
            {
                RenderAppIcon(directory);
                left.Recording.Freeze();
                right.Recording.Freeze();
                void Image(Control visual, string name)
                {
                    var size = visual.Bounds.Size;
                    using var bmp = new RenderTargetBitmap(new PixelSize((int)size.Width * 2, (int)size.Height * 2), new Vector(192, 192));
                    bmp.Render(visual);
                    bmp.Save(Path.Combine(directory, name + ".png"), PngBitmapEncoderOptions.Default);
                }
                async Task Layout()
                {
                    await Task.Delay(150);
                    await Dispatcher.UIThread.InvokeAsync(() => host.UpdateLayout(), DispatcherPriority.Background);
                }
                for (int index = 0; index < 4; index++)
                {
                    var name = new[] { "record", "draft", "today", "voices" }[index];
                    left.Select(index);
                    right.Select(index);
                    await Layout();
                    foreach (var panel in new[] { left, right })
                        panel.Height = Math.Ceiling(panel.Bounds.Height - panel.Viewport.Bounds.Height + panel.Body.Bounds.Height);
                    await Layout();
                    Console.WriteLine($"{name} · {left.Bounds} · scroll {left.Viewport.Extent} / {left.Viewport.Viewport}");
                    Image(left, name + "-dark");
                    Image(right, name + "-light");
                }
                left.Height = 580;
                left.Select(0); right.Select(1); await Layout();
                Check(left.Recording.Media.PreviewBox.Bounds.Width > 350, "Monitor width");
                void Click(Button b) => b.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
                void Check(bool state, string text)
                {
                    if (!state) throw new InvalidOperationException(text);
                    Console.WriteLine("OK " + text);
                }
                if (OperatingSystem.IsMacOS())
                {
                    var request = new RecordView();
                    request.Media.Attach(host, new PendingPicker());
                    request.Media.SetOpen(true);
                    SourceTests.Share(request.Media, "Entire screen…");
                    Check(request.KeepOpen, "hold while choosing a display");
                    Click(request.Media.Collapse);
                    Check(!request.KeepOpen, "cancelled picker releases the panel");
                    request.Media.ConfigurePresets([new("Conference", "Application…", true, true, false)]);
                    SourceTests.Share(request.Media, "Auto draft · Conference");
                    Click(request.Media.Collapse);
                    Check(request.ActivePreset == null, "canceling the picker never enables automatic drafts");
                    request.Media.Release();
                }
                var media = left.Recording.Media;
                void CheckDeviceRows()
                {
                    var source = media.SourceButton.Bounds;
                    var mic = media.MicButton.Bounds;
                    Check(source.X == mic.X && source.Width == mic.Width && source.Height == mic.Height &&
                        media.Rescan.Bounds.X == media.TestButton.Bounds.X &&
                        media.Rescan.Bounds.Width == media.TestButton.Bounds.Width, "aligned device fields and actions");
                    var share = media.SourceButton.TranslatePoint(default, left)!.Value;
                    var microphone = media.MicButton.TranslatePoint(default, left)!.Value;
                    var captions = left.Recording.LanguageButton.TranslatePoint(default, left)!.Value;
                    Check(share.X == microphone.X && share.X == captions.X, "aligned recording labels");
                    Check(share.X - media.TranslatePoint(default, left)!.Value.X >= 100,
                        "room between recording labels and fields");
                    if (!media.MicFeedback.IsVisible)
                        Check(Math.Abs((microphone.Y - share.Y) - (captions.Y - microphone.Y)) <= 1,
                            "even spacing between share, microphone and captions");
                }
                CheckDeviceRows();
                Check(media.PreviewBox.Bounds.Height == 252 && media.SourceName.FontSize == 12 &&
                    left.Recording.Language.FontSize == 12, "large monitor and 12 pt panel by default");
                var idleWidth = media.MicButton.Bounds.Width;
                Check(new Typeface(media.SourceName.FontFamily).GlyphTypeface.FamilyName == "Poppins" &&
                    new Typeface(media.TestButton.FontFamily).GlyphTypeface.FamilyName == "Poppins",
                    "Poppins on labels and controls");
                media.Attach(host, new PendingPicker());
                Click(media.TestButton);
                await Layout();
                CheckDeviceRows();
                Check(media.MicButton.Bounds.Width == idleWidth, "testing keeps the microphone selector in place");
                Check(media.MicFeedback.IsVisible, "test shows microphone feedback below device fields");
                Click(media.TestButton);
                Check(!media.MicFeedback.IsVisible, "idle devices hide microphone feedback");
                media.Release();
                SourceTests.Run(host, Check);
                var record = left.Recording;
                Click(record.StartButton);
                await Layout();
                left.Height = Math.Ceiling(left.Bounds.Height - left.Viewport.Bounds.Height + left.Body.Bounds.Height);
                await Layout();
                Image(left, "captions-dark");
                Check(record.Lines.Children.Count >= 6 && record.Transcript.IsVisible, "inline captions");
                Click(record.Smaller);
                Check(record.CaptionSize == 11, "smaller text");
                Click(record.Larger);
                record.ChooseLanguage("Off");
                Check(!record.Transcript.IsVisible, "no captions when off");
                record.ChooseLanguage("English");
                Check(record.Transcript.IsVisible && record.CaptionSize == 12, "English + default type size");
                Click(record.Media.Collapse);
                Check(!record.Media.PreviewBox.IsVisible, "hide monitor");
                Click(record.Media.Collapse);
                Check(record.Media.PreviewBox.IsVisible, "show monitor");
                Click(record.Discard); Check(left.CancelEdit() && record.InCall.IsVisible, "discard confirmation");
                Click(left.Pin); Check(record.KeepOpen, "pin");
                record.MustInclude.Text = "Review deadlines";
                Click(left.MuteButton);
                Check(left.LiveHeader.IsVisible && left.MicIcon.Kind == "mute" && left.Status.Icon == Indicator.Muted,
                    "muted recording header stays above the scroll area");
                await Layout();
                Image(left, "muted-dark");

                Check(left.Recording.Muted, "Mute");
                left.Recording.Point.Text = "Send pricing";
                Click(left.Recording.MarkButton);
                Click(left.Recording.StopButton);
                Check(left.Draft.IsVisible && left.Draft.MarkedPoint.Text!.Contains("Send pricing"), "Marker to draft");
                Check(left.Draft.MarkedPoint.Text!.Contains("Review deadlines"), "must include to draft");
                Click(left.RecordTab);
                Click(left.PeopleTab); Check(left.People.IsVisible, "voice library");
                Click(right.Draft.ChooseProject);
                right.Draft.ProjectName.Text = "Studio North";
                await Layout();
                Image(right, "project-light");
                Click(right.Draft.UseProjectButton);
                Check(right.Draft.Route.Text!.Contains("Studio North"), "Project selection");
                Click(right.Draft.DestinationButton);
                Check(right.Draft.Route.Text!.Contains("Project Alfa"), "Notion and local choices are separate");
                Click(right.Draft.ChooseProject);
                right.Draft.ProjectName.Text = "Beta";
                Check(right.CancelEdit() && !right.Draft.Route.Text!.Contains("Beta"), "Cancel");
                right.Draft.TestTask.IsChecked = false;
                Click(right.Draft.SaveButton);
                Check(right.Today.IsVisible && right.Today.Mine.Children.Count == 4 && right.Today.Others.Children.Count == 2, "Selected task only");
                Click(right.DraftTab);
                Click(right.Draft.SaveButton);
                Check(right.Today.Mine.Children.Count == 4, "No duplicate on another save");
                right.Today.NewTask.Text = "Confirm demo";
                await Layout();
                Click(right.Today.AddButton);
                Check(right.Today.Mine.Children.Count == 5, "Add personal task");
                Click(right.RecordTab);
                Check(right.Recording.IsVisible, "Navigate back to Record");
                using var sample = ShellTests.Sample();
                await right.ReadTranscript(sample);
                right.Height = 565;
                await Layout();
                Check(right.Reader.IsVisible && !right.Recording.IsVisible && right.Reader.Results.ItemCount == 2, "read-only transcript");
                Image(right, "transcript-light");
                right.Reader.Search.Text = "gUest";
                await Layout();
                Check(right.Reader.Results.ItemCount == 1, "find speaker");
                right.Reader.Search.Text = "SÌ";
                await Layout();
                Check(right.Reader.Results.ItemCount == 1, "find text");
                Click(right.Reader.Larger);
                Check(right.Reader.Results.FontSize == 13 && right.Recording.CaptionSize == 13, "shared type size");
                Click(right.Reader.Back);
                Check(right.Recording.IsVisible && right.Reader.Results.ItemCount == 0, "return to recording and clear file");
                await right.ReadTranscript(new MemoryStream());
                Check(right.Reader.Empty.IsVisible && !right.Reader.Search.IsEnabled, "invalid transcript");
                Check(right.CancelEdit() && right.Recording.IsVisible, "Esc closes transcript");
                var sampleSettings = new Preferences
                {
                    RecorderName = "Sam Lee", Vault = "/Notes", Tasks = "/Tasks", Recordings = "/Meetings",
                    Inbox = "Inbox", Pictures = "Attachments", Captions = "Italian", Assistant = "automatic",
                    Presets = [new("Weekly sync", "Audio only", true, false, false)]
                };
                sampleSettings.Providers = [
                    new() { Name = "Claude Work", Command = "~/.local/bin/claude-work" },
                    new() { Name = "Claude Personal", Command = "/opt/homebrew/bin/claude", ConfigFolder = "~/.claude" },
                    new() { Name = "Codex", Kind = "codex", Command = "~/.local/bin/codex" }];
                sampleSettings.DraftProfile = sampleSettings.Providers[0].Id;
                var settings = new SettingsWindow(sampleSettings, _ => { }, _ => { }, () => false)
                {
                    Opacity = 0, ShowActivated = false, ShowInTaskbar = false, RequestedThemeVariant = ThemeVariant.Dark,
                    WindowDecorations = WindowDecorations.None
                };
                settings.Show();
                await Layout();
                if (OperatingSystem.IsMacOS() && File.Exists(Path.Combine(AppContext.BaseDirectory, "libStudioMenu.dylib")))
                    Check(settings.Sidebar.Classes.Contains("glass") && settings.Backdrop.Background is ISolidColorBrush { Color.A: 0 },
                        "Native sidebar material behind a transparent rail");
                for (int i = 0; i < SettingsWindow.Pages.Length; i++)
                {
                    settings.Select(i);
                    await Layout();
                    settings.UpdateLayout();
                    var row = (ListBoxItem)settings.Navigation.Items[i]!;
                    Check(row.IsSelected && row.Bounds.Width == settings.Sidebar.Bounds.Width &&
                        row.TranslatePoint(default, settings.Sidebar)?.X == 0, "Full-width settings row");
                    var page = settings.Sections.Children[i];
                    var headers = page.GetVisualDescendants().OfType<TextBlock>()
                        .Where(h => h.Classes.Contains("subheading")).ToArray();
                    var left = settings.Heading.TranslatePoint(default, settings)?.X;
                    Check(page.IsVisible && headers.Length > 0 && headers.All(h =>
                        h.FontSize > settings.FontSize && h.FontSize < settings.Heading.FontSize &&
                        h.TranslatePoint(default, settings)?.X == left), "Aligned settings subheadings");
                    Check(!page.GetVisualDescendants().OfType<Border>().Any(b => b.Classes.Contains("card")),
                        "Settings sections without cards");
                    Check(settings.Scroll.Extent.Width <= settings.Scroll.Viewport.Width + 1, "Settings width");
                    Image((Control)settings.Content!, "settings-" + SettingsWindow.Pages[i].ToLowerInvariant());
                }
                settings.Select(SettingsWindow.Pages.Length);
                for (int step = 0; step < 5; step++)
                {
                    settings.GoToStep(step);
                    await Layout();
                    settings.UpdateLayout();
                    Check(settings.CurrentStep == step && settings.Steps.IsVisible &&
                        settings.Previous.IsVisible == (step > 0) && settings.Next.IsVisible == (step < 4)
                        && settings.Save.IsVisible == (step == 4), $"Setup step {step + 1}");
                    Check(settings.Scroll.Extent.Width <= settings.Scroll.Viewport.Width + 1, "Setup width");
                    Image((Control)settings.Content!, "guide-" + step);
                }
                Click(settings.Previous);
                Check(settings.CurrentStep == 3 && !settings.Save.IsVisible, "Go back without saving");
                Click(settings.Next);
                Check(settings.CurrentStep == 4 && settings.Save.IsVisible, "Return to setup summary");
                settings.RequestedThemeVariant = ThemeVariant.Light;
                settings.Select(0);
                await Layout();
                Image((Control)settings.Content!, "settings-light");
                settings.Close();
                await SetupTests.Exercise(Check);
                WindowsRecordingTests.AttachDevices(host, right.Recording, directory);
                await Layout();
                right.Height = Math.Ceiling(right.Bounds.Height - right.Viewport.Bounds.Height + right.Body.Bounds.Height);
                await Layout();
                Check(right.Recording.StartLabel.Text == "Record" && !right.Recording.Media.MicFeedback.IsVisible,
                    "recording setup with idle microphone");
                Check(right.Recording.Media.HasFrame && !right.Recording.Media.Empty.IsVisible &&
                    right.Recording.Media.SourceName.Text == "Entire screen", "live preview without extra clicks");
                Image(right, "setup-light");
                right.FindAncestorOfType<ThemeVariantScope>()!.RequestedThemeVariant = ThemeVariant.Dark;
                await Layout();
                Image(right, "setup-dark");
                int captionSize = right.Recording.CaptionSize;
                foreach (int points in new[] { 11, 13, 14 })
                {
                    right.SetTextSize(points);
                    await Layout();
                    right.Height = Math.Ceiling(right.Bounds.Height - right.Viewport.Bounds.Height + right.Body.Bounds.Height);
                    await Layout();
                    var controls = right.Recording.Media;
                    Check(controls.SourceName.FontSize == points && controls.MicName.FontSize == points &&
                        right.Recording.Language.FontSize == points && controls.TestButton.FontSize == points &&
                        right.Recording.CaptionSize == captionSize, $"independent {points} pt panel text");
                    Check(controls.PreviewBox.Bounds.Height == 252 &&
                        right.Viewport.Extent.Height <= right.Viewport.Viewport.Height + 1 &&
                        right.Viewport.Extent.Width <= right.Viewport.Viewport.Width + 1, "fixed monitor and no overflow");
                    Image(right, $"setup-{points}");
                }
                right.Recording.Media.Release();
                right.Width = 400;
                right.Height = 330;
                await Layout();
                Check(right.Viewport.Extent.Height > right.Viewport.Viewport.Height && right.Viewport.Extent.Width <= right.Viewport.Viewport.Width + 1, "Compact window has vertical scrolling only");
                desktop.Shutdown();
            }
            catch (Exception e)
            {
                Console.Error.WriteLine(e);
                desktop.Shutdown(1);
            }
        };
    }
}
