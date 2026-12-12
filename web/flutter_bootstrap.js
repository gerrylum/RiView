{{flutter_js}}
{{flutter_build_config}}

// the app draws into #app, which index.html sizes: iOS 26 reports a home-screen app's page one
// status bar short, and Flutter's own full-page sizing goes by that figure
_flutter.loader.load({
  onEntrypointLoaded: async (engineInitializer) => {
    const appRunner = await engineInitializer.initializeEngine({
      hostElement: document.querySelector('#app'),
    });
    await appRunner.runApp();
    // in case the first-frame event never comes, the loading screen still goes
    setTimeout(() => window.riviewHideSplash && window.riviewHideSplash(), 1500);
  },
});
