from playwright.sync_api import sync_playwright
import json,os
with sync_playwright() as p:
    b=p.chromium.launch(executable_path='/usr/bin/google-chrome',args=['--no-sandbox'])
    def ouvrir(theme,fichier='null'):
        pg=b.new_page(viewport={'width':1040,'height':772},color_scheme=theme)
        pg.err=[]; pg.on('pageerror',lambda e:pg.err.append(str(e)))
        pg.add_init_script("""window.recus=[];window.simuler=m=>{recus.push(JSON.parse(JSON.stringify(m)));
          if(m.action==='pret')setTimeout(()=>recevoirReglages(%s),10);
          if(m.action==='vibrer')resultatVibration(true);
          if(m.action==='ajouterApp')appsChoisies({but:m.but,apps:m.but==='profils'?[{id:'com.spotify',nom:'Spotify',chemin:'/x',icone:''}]:[{id:'com.a',nom:'Notes',chemin:'/a',icone:''},{id:'com.b',nom:'Safari',chemin:'/b',icone:''},{id:'com.c',nom:'Figma',chemin:'/c',icone:''}]});
          if(m.action==='appliquer')setTimeout(()=>resultatApplication(window.rate||null),50)}"""%fichier)
        pg.goto('file://'+os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)),'../src/interface.html'))); pg.wait_for_timeout(1900); return pg
    pg=ouvrir('light')
    R=lambda:pg.evaluate('JSON.parse(JSON.stringify(r))'); E=lambda:pg.inner_text('#etat'); ap=lambda:pg.is_enabled('#appliquer')
    F=lambda n:pg.click(f'#choix button:has(span:text-is("{n}"))')
    env=lambda:pg.evaluate('recus.filter(m=>m.action=="appliquer").pop().reglages')
    def T(n,c): print('OK' if c else 'KO',n,'' if c else (json.dumps(R())[:600],E()))
    T('depart',not ap() and 'Appliqué' in E()); pg.screenshot(path='s1.png')
    # ancien fichier de réglages sans les nouvelles clés
    q=ouvrir('light',"{version:1,bords:{gauche:['son','son'],droite:['clavier','clavier'],bas:['apps','apps'],haut:['ecran','musique']},fonctions:{son:{couleur:'#ff9a5c',taille:1.2,vitesse:1}},vibration:true,zone:1,exclues:[]}")
    print('OK' if q.evaluate("r.bords.gauche[0]==='son'&&r.fonctions.son.taille===1.2&&r.fonctions.minuteur.vitesse===1&&r.actif&&r.apparence==='goutte'") and not q.is_enabled('#appliquer') and not q.err else 'KO','anciens reglages conserves',q.err); q.close()
    pg.click('#p-gauche0'); F('Minuteur'); T('minuteur a gauche, ecran libere',R()['bords']['gauche']==['minuteur']*2)
    pg.wait_for_timeout(1700); pg.screenshot(path='s2.png')
    pg.click('#appliquer'); pg.wait_for_timeout(120); T('applique',env()['bords']['gauche']==['minuteur']*2 and not ap())
    pg.click('#plusprofil'); T('profil cree = copie',R()['profils'][0]['bords']==R()['bords'] and pg.evaluate('portee')==0)
    pg.click('#p-gauche0'); F('Son'); x=R(); T('profil a part',x['profils'][0]['bords']['gauche']==['son','son'] and x['profils'][0]['bords']['haut']==['minuteur','musique'] and x['bords']['gauche']==['minuteur']*2)
    pg.wait_for_timeout(1700); pg.screenshot(path='s3.png')
    pg.click('#actif + *') if False else pg.click('#actif'); pg.wait_for_timeout(120); e=env(); T('interrupteur immediat, sans le reste',e['actif'] is False and e['profils']==[] and ap())
    pg.evaluate("window.rate='Raté'"); pg.click('#actif'); pg.wait_for_timeout(120); T('interrupteur : echec annule',R()['actif'] is False and 'Raté' in E()); pg.evaluate("window.rate=null")
    pg.click('#actif'); pg.wait_for_timeout(120); T('rallume',env()['actif'] is True)
    pg.click('#portees button:text-is("Partout")'); pg.click('#p-bas0'); pg.click('#modeapps button >> nth=1'); pg.click('#plusapps'); T('ma liste',[a['nom'] for a in R()['apps']['liste']]==['Notes','Safari','Figma'])
    pg.click('[aria-label="Monter Figma"]'); pg.click('[aria-label="Retirer Notes"]'); T('ordre',[a['nom'] for a in R()['apps']['liste']]==['Figma','Safari'])
    pg.click('#apparence button >> nth=1'); pg.wait_for_timeout(1700); pg.screenshot(path='s4.png')
    pg.click('#force button >> nth=2'); T('vibration essayee',pg.evaluate("recus.filter(m=>m.action=='vibrer').pop().force")==3 and 'senti' in pg.inner_text('#essai'))
    pg.click('#pourcentage'); pg.click('#apparence button >> nth=2'); pg.click('#p-droite0'); pg.wait_for_timeout(1700); pg.screenshot(path='s5.png')
    pg.click('#appliquer'); pg.wait_for_timeout(120); e=env(); json.dump(e,open('exemple.json','w'),ensure_ascii=False,indent=1); T('envoi complet sans icones','icone' not in json.dumps(e) and e['apparence']=='fine' and e['pourcentage'] and e['force']==3 and not ap())
    pg.click('#portees button:text-is("Spotify")'); pg.click('#moinsprofil'); T('profil retire',R()['profils']==[] and ap()); pg.click('#annuler'); T('annuler le rend',len(R()['profils'])==1)
    n=0
    for st in range(3):
        pg.click(f'#apparence button >> nth={st}')
        for bord in ['gauche0','bas0','droite0']:
            for f in ['Écran','Externe','Clavier','Chaleur','Sombre','Éveillé','Son','Sortie','Bruit','Musique','Vitesse','Apps','Fenêtres','Ranger','Bureaux','Onglets','Zoom','Copies','Capture','Raccourcis','Infos','Minuteur','Pomodoro','Ambiance','Rien']:
                pg.click('#p-'+bord); F(f); pg.evaluate('image(1,.6)'); n+=1; assert 'NaN' not in pg.inner_html('#apercu') and 'undefined' not in pg.inner_html('#apercu')
    print('OK apercus',n,'erreurs',pg.err, 'debordement',pg.evaluate("['gauche','droite'].map(i=>document.getElementById(i).scrollHeight-document.getElementById(i).clientHeight).concat(document.documentElement.scrollWidth-innerWidth)"))
    a=ouvrir('light')
    a.evaluate("demarrer({premiere:true,version:'4.0'})"); a.wait_for_timeout(900); a.screenshot(path='a1.png')
    ok=lambda n,c: print('OK' if c else 'KO',n)
    ok('accueil : 3 gestes',a.locator('#pas li').count()==3)
    a.evaluate("gesteFait('ecran')"); ok('geste coche',a.locator('#pas .fait').count()==1); a.evaluate("gesteFait('ecran');gesteFait('chaleur')"); ok('sans doublon',a.locator('#pas .fait').count()==1)
    a.wait_for_timeout(700); a.screenshot(path='a2.png')
    a.evaluate("etatFond('Probleme test')"); ok('erreur visible a l accueil','Probleme' in a.inner_text('#phrase')); a.evaluate("etatFond(null)")
    a.evaluate("gesteFait('son');gesteFait('apps')"); ok('fini',a.inner_text('#commencer')=='Commencer'); a.screenshot(path='a3.png')
    a.click('#commencer'); ok('accueil vu',a.evaluate("recus.some(m=>m.action=='accueilVu')") and a.is_hidden('#accueil'))
    a.click('#demo'); a.wait_for_timeout(200); a.screenshot(path='a4.png'); a.click('#offre [data-fermer]')
    a.click('#aidebtn'); ok('en marche',a.inner_text('#fond')=='En marche'); a.screenshot(path='a5.png')
    a.click('#enlever'); ok('confirmation, rien envoye',a.is_visible('#oui') and not a.evaluate("recus.some(m=>m.action=='desinstaller')")); a.click('#garder'); a.click('#relancer'); ok('relance',a.evaluate("recus.some(m=>m.action=='relancer')")); a.evaluate('etatFond(null)')
    a.click('#enlever'); a.click('#oui'); ok('desinstalle apres confirmation',a.evaluate("recus.some(m=>m.action=='desinstaller')"))
    a.keyboard.press('Escape'); a.evaluate("gesteFait('musique')"); a.wait_for_timeout(280); a.screenshot(path='a6.png'); print('erreurs',a.err)
    q=ouvrir('light'); q.click('#p-droite0'); q.click('#choix button:has(span:text-is("Sortie"))')
    ok('liste demandee une fois',q.evaluate("recus.filter(m=>m.action=='sorties').length")==1)
    L="[{nom:'Haut-parleurs MacBook Air',cle:'71',etat:'%s'},{nom:'AirPods Pro',cle:'AA',etat:'%s'},{nom:'Enceinte salon',cle:'BB',etat:'absente'}]"
    q.evaluate("recevoirSorties({liste:"+L%('active','absente')+"})"); q.click('#sorties button >> nth=1'); ok('demande envoyee',q.evaluate("recus.at(-1).cle")=='AA' and q.is_disabled('#sorties button >> nth=2')); q.screenshot(path='o1.png')
    q.evaluate("recevoirSorties({resultat:'ok',liste:"+L%('prete','active')+"})"); ok('resultat affiche','AirPods Pro' in q.inner_text('#essaisortie')); q.wait_for_timeout(1500); q.screenshot(path='o2.png')
    q.evaluate("choixSortie='BB';recevoirSorties({resultat:'introuvable',liste:"+L%('active','absente')+"})"); ok('introuvable','Enceinte' in q.inner_text('#essaisortie')); print(q.err)
    w=ouvrir('light'); W=lambda:w.evaluate('JSON.parse(JSON.stringify(r))'); G=lambda n:w.click(f'#choix button:has(span:text-is("{n}"))'); wenv=lambda:w.evaluate('recus.filter(m=>m.action=="appliquer").pop().reglages')
    avant=W()['bords']
    w.click('#ambiances button >> nth=1'); w.wait_for_timeout(150); x=W(); ok('ambiance Film appliquee tout de suite',x['ambiance']=='film' and x['apparence']=='fine' and x['bords']['bas']==['chaleur','eveil'] and wenv()['ambiance']=='film' and not w.is_enabled('#appliquer') and 'film' not in x['ambiances'] and x['ambiances']['travail']['bords']==avant)
    w.wait_for_timeout(1500); w.screenshot(path='n1.png')
    w.click('#ambiances button >> nth=0'); w.wait_for_timeout(150); x=W(); ok('retour a Travail',x['bords']==avant and x['apparence']=='goutte' and x['ambiances']['film']['apparence']=='fine')
    json.dump(wenv(),open('ambiance.json','w'))
    w.evaluate("etatAcces(false)"); w.click('#p-bas0'); G('Fenêtres'); ok('autorisation demandee',w.is_visible('#acces')); w.click('#donneracces'); ok('bouton',w.evaluate("recus.at(-1).quoi")=='acces'); w.wait_for_timeout(1500); w.screenshot(path='n2.png'); w.evaluate("etatAcces(true)"); ok('accordee',w.is_hidden('#acces'))
    G('Infos'); w.fill('#ville','Liège'); w.keyboard.press('Enter'); ok('ville cherchee',w.evaluate("recus.at(-1).nom")=='Liège'); w.evaluate("recevoirVilles({results:[{name:'Liège',admin1:'Wallonie',country:'Belgique',latitude:50.63373,longitude:5.56749},{name:'Liege',country:'Allemagne',latitude:1,longitude:2}]})"); w.screenshot(path='n3.png'); w.click('#villes button >> nth=0'); ok('ville choisie',W()['ville']=={'nom':'Liège','lat':50.63,'lon':5.57})
    w.evaluate("recevoirVilles({})"); ok('ville inconnue','Aucune' in w.inner_text('#villes')); w.evaluate("recevoirVilles(null)"); ok('hors ligne','connexion' in w.inner_text('#villes'))
    w.click('#touche'); w.keyboard.press('b'); ok('raccourci sans modificateur refuse',W()['raccourci'] is None); w.keyboard.press('Control+Alt+KeyB'); ok('raccourci',W()['raccourci']['touche']==11 and W()['raccourci']['mods']==4096+2048 and w.inner_text('#touche').startswith('⌃⌥'))
    G('Pomodoro'); w.fill('#ptravail','500'); w.keyboard.press('Tab'); ok('pomodoro borne',W()['pomodoro']['travail']==90)
    w.click('#appliquer'); w.wait_for_timeout(120); ok('tout est envoye',wenv()['raccourci']['touche']==11 and wenv()['ville']['nom']=='Liège')
    w.evaluate("var c=pourEnvoi();c.actif=false;rechargerReglages(c)"); ok('coupe par raccourci',W()['actif'] is False and not w.is_enabled('#appliquer'))
    w.click('#p-gauche0'); G('Zoom'); w.evaluate("c.actif=true;rechargerReglages(c)"); ok('garde les changements en attente',W()['actif'] is True and W()['bords']['gauche'][0]=='zoom' and w.is_enabled('#appliquer'))
    w.click('#annuler'); w.evaluate("var e=pourEnvoi();e.bords.gauche=['theme','theme'];importerReglages(e)"); ok('import en attente',W()['bords']['gauche'][0]=='theme' and w.is_enabled('#appliquer') and 'importés' in w.inner_text('#etat'))
    w.click('#aidebtn'); w.click('#voirstats'); w.evaluate("var d=new Date(),k=d.getFullYear()+'-'+String(d.getMonth()+1).padStart(2,'0')+'-'+String(d.getDate()).padStart(2,'0');recevoirStats({[k]:{son:142,ecran:96,apps:88,musique:51,onglets:33,copies:12},'2020-01-01':{son:999}})"); ok('stats',w.inner_text('#resumestats').startswith('422')); w.wait_for_timeout(200); w.screenshot(path='n4.png')
    w.click('#effacerstats'); ok('stats effacees','Aucun' in w.inner_text('#resumestats')); print('erreurs2',w.err)
    v=ouvrir('dark'); v.evaluate("etatAcces(false)"); v.click('#p-haut0'); v.click('#choix button:has(span:text-is("Copies"))'); v.wait_for_timeout(1600); v.screenshot(path='n5.png'); v.click('#demo'); v.wait_for_timeout(200); v.screenshot(path='n6.png'); print('erreurs3',v.err, v.evaluate("[...document.querySelectorAll('#choix button span')].filter(e=>e.scrollWidth>e.parentElement.clientWidth).map(e=>e.textContent)"))
    b.close()
