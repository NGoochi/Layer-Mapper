  ============================================
   EVENT LAYER MAPPER
   AutoCAD 2026 Plugin  -  v1.0
   EnterTech
  ============================================

  WHAT IS THIS?
  -------------
  A docked palette inside AutoCAD that automates
  DWG cleanup and semantic layer assignment for
  the NZICC federated BIM model.

  It explodes linked Revit blocks, normalises
  entity properties, matches block names to
  layers using wildcard rules, and applies the
  assignments to the drawing in one click.


  REQUIREMENTS
  ------------
  - AutoCAD 2026 (Windows, 64-bit)
  - Microsoft Edge WebView2 Runtime
    (usually already installed with Windows 10/11)


  INSTALL
  -------
  1. Close AutoCAD if it is running
  2. Double-click  Install.bat
  3. Follow the on-screen prompts
  4. Open AutoCAD 2026
  5. Type  ELM  and press Enter
  6. The Event Layer Mapper palette appears
     -- dock it wherever you like


  UNINSTALL
  ---------
  1. Close AutoCAD
  2. Double-click  Uninstall.bat


  HOW TO USE
  ----------
  1. Open your DWG in AutoCAD
  2. Type ELM to open the palette
  3. PRE-PROCESS section:
     - The default linked block patterns are
       already loaded (edit as needed)
     - Click RUN to explode, normalise, and purge
  4. RULES tab:
     - Review / edit wildcard rules
     - Use "Find Block" to pick a block and
       auto-create a rule from its name
     - Save / Load rulesets as JSON files
  5. Click RUN ENGINE to match blocks to layers
  6. Review results in the BLOCKS tab
     - Override individual blocks if needed
  7. Click APPLY to commit layer assignments
     - Only changed assignments are applied
     - Safe to run multiple times

  LAYER MANAGER (in Pre-Process section):
     - Tick "Layer Manager" to reveal options
     - Import CSV: load layer definitions from
       a CSV file (name,color,linetype,...)
     - Export CSV: save current layer schema
     - Load to DWG: create/update all layers
       in the current drawing


  FILE STRUCTURE
  --------------
  README.txt                    <-- you are here
  Install.bat                   <-- run this to install
  Uninstall.bat                 <-- run this to uninstall
  EventLayerMapper.bundle\      <-- plugin package
    PackageContents.xml
    Contents\
      EventLayerMapper.dll
      WebView2Loader.dll
      bridge.lsp
      ui\   (palette HTML/JS/CSS)
      config\ (layer schema + default rules)


  SUPPORT
  -------
  Contact the EnterTech team for help.

  ============================================
