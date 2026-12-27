#!/usr/bin/env node
/* Java project diagnostic export. Node.js >= 18, JDK >= 17 (21 recommended).
 * Local only: no networking, no automatic compilation or external dependencies.
 */
(async function () {
  const fs = await import('node:fs/promises');
  const path = await import('node:path');
  const os = await import('node:os');
  const { spawn } = await import('node:child_process');
  const help = `Usage:
node export-java-diagnostic.js <project> [output-directory] [options]

--focus A,B           Full source of selected classes or exact relative paths
--all-source          Full source of every indexed production Java file
--imports             Include imports in signature index
--include-tests       Include test Java sources
--exclude a,b         Exclude directory names or exact relative paths
--log compile.log     Include selected Maven ERROR lines (review before sharing)
--java /path/to/java  JDK executable; defaults to JAVA_HOME/bin/java or PATH
--java-release 21     Java source version (defaults to JDK version)
--keep-format         Keep Java source formatting and comments
--overwrite           Replace this tool's existing report files only
--help                Show help

Default: project inventory and Java signatures, no source bodies, no configs.
--focus accepts exact Java basenames (with or without .java) or relative paths.
Non-Java config files are emitted only if explicitly selected by relative path.
Reports are local; check for sensitive information before sharing.
`;
  const args = process.argv.slice(2);
  if (!args.length || args.includes('--help') || args.includes('-h')) {
    console.log(help); return;
  }
  const pos = [], focus = [], exclude = new Set(), opts = {};
  for (let i=0;i<args.length;i++) {
    const a=args[i];
    if (['--focus','--exclude','--log','--java','--java-release'].includes(a)) {
      const v=args[++i]; if (!v || v.startsWith('--')) throw Error('Missing value: '+a);
      if (a==='--focus') focus.push(...v.split(',').map(s=>s.trim().replaceAll('\\','/')).filter(Boolean));
      else if(a==='--exclude') for(const p of v.split(',')) exclude.add(p.trim().replaceAll('\\','/'));
      else opts[a]=v;
    } else if (['--all-source','--imports','--include-tests','--keep-format','--overwrite'].includes(a)) opts[a]=true;
    else if(a.startsWith('-')) throw Error('Unknown option: '+a);
    else pos.push(a);
  }
  if(pos.length<1||pos.length>2) throw Error(help);
  const root=await fs.realpath(path.resolve(pos[0]));
  if(!(await fs.stat(root)).isDirectory()) throw Error('Project must be a directory');
  const out=path.resolve(pos[1]||path.join(root,'diagnostic-export'));
  if(out===root) throw Error('Use a separate output directory');
  const ignored=new Set(['.git','.svn','.hg','.idea','.settings','.gradle','.cache','node_modules','target','build','out','bin','dist','coverage']);
  const tests=new Set(['test','tests','__tests__','testfixtures','integrationtest','integration-tests','e2e']);
  const resources=/\.(xml|ya?ml|properties|sql|json|wsdl|xsd|gradle|kts|groovy|conf|config|sh|bat|cmd|ps1|html|ftl|vm|txt|md|js|ts|css)$/i;
  const javaFiles=[], otherFiles=[], skipped=[], warnings=[];
  const relative=p=>path.relative(root,p).split(path.sep).join('/');
  const self=await fs.realpath(process.argv[1]);
  const reportNames=['00-project.txt','01-signatures.txt','02-selected-source.txt','03-compile-errors.txt'];
  async function walk(dir){
    for(const entry of (await fs.readdir(dir,{withFileTypes:true})).sort((a,b)=>a.name.localeCompare(b.name))){
      const p=path.join(dir,entry.name), r=relative(p), n=entry.name;
      if(entry.isSymbolicLink()||p===out||p===self||n==='.env'||n.startsWith('.env.')) continue;
      if(entry.isDirectory()){
        if(n.startsWith('.')||ignored.has(n)||exclude.has(n)||exclude.has(r)||(!opts['--include-tests']&&tests.has(n.toLowerCase()))){skipped.push(r);continue;}
        await walk(p);
      }else if(entry.isFile()){
        if(exclude.has(r)||exclude.has(n)||reportNames.includes(n))continue;
        if(n.endsWith('.java')){
          if(!opts['--include-tests']&&/^(Test[A-Z_$].*|.*(?:Test|Tests|IT|TestCase|ITCase|Spec))\.java$/.test(n)){skipped.push(r);continue;}
          javaFiles.push(p);
        }else if(resources.test(n)||['Dockerfile','Jenkinsfile','mvnw','gradlew'].includes(n)) otherFiles.push(p);
      }
    }
  }
  await walk(root);
  if(!javaFiles.length) throw Error('No Java files found; check project path and exclusions.');
  const selected=new Set();
  for(const name of focus){
    const hits=[...javaFiles,...otherFiles].filter(p=>{
      const r=relative(p), base=path.basename(p);
      return r===name || (p.endsWith('.java')&&!name.includes('/')&&(base===name||base===name+'.java'));
    });
    if(!hits.length) warnings.push('Focus not found: '+name);
    else if(hits.length>1) throw Error('Ambiguous focus '+name+'; use exact relative path: '+hits.map(relative).join(', '));
    else selected.add(hits[0]);
  }
  if(opts['--all-source']) for(const p of javaFiles) selected.add(p);
  const utf8=new TextDecoder('utf-8',{fatal:true});
  async function read(p){return utf8.decode(await fs.readFile(p));}

  // Remove comments only when lexically outside Java literals.
  // Preserve all text-block whitespace and fall back for Unicode escapes.
  function compactJava(s){
    if(/\\u+[\da-fA-F]{4}/.test(s)) return s;
    let state='code', result='', i=0;
    while(i<s.length){
      const c=s[i], pair=s.slice(i,i+2), triple=s.slice(i,i+3);
      if(state==='code'){
        if(pair==='//'){i+=2;while(i<s.length&&!/[\r\n]/.test(s[i]))i++;continue;}
        if(pair==='/*'){const end=s.indexOf('*/',i+2);if(end<0)return s;result+=' '+s.slice(i,end+2).replace(/[^\r\n]/g,'');i=end+2;continue;}
        if(triple==='"""'){state='text';result+=triple;i+=3;continue;}
        if(c==='"')state='string';else if(c==="'")state='char';
      }else{
        if(c==='\\'){result+=s.slice(i,i+2);i+=2;continue;}
        if(state==='text'&&triple==='"""'){state='code';result+=triple;i+=3;continue;}
        if((state==='string'&&c==='"')||(state==='char'&&c==="'"))state='code';
      }
      result+=c;i++;
    }
    if(state!=='code')return s;
    // To avoid changing text-block values, keep all line formatting when one exists.
    if(result.includes('"""'))return result;
    return result.split(/\r\n|\n|\r/).map(x=>x.trim()).filter(Boolean).join('\n')+'\n';
  }

  // Javac's parse-only AST: no resolving dependencies, loading project classes,
  // annotation processing, compiling project files or running application code.
  const helper=String.raw`
import java.io.*;
import java.util.*;
import javax.tools.*;
import com.sun.source.tree.*;
import com.sun.source.util.*;

class JavaOutline {
  static Trees trees;
  static CompilationUnitTree unit;
  static boolean imports;
  static String flat(Object x) {return x==null?"":x.toString().replaceAll("\\s+"," ").trim();}
  static String join(List<?> x,String separator){return String.join(separator,x.stream().map(JavaOutline::flat).toList());}
  static String mods(ModifiersTree m){
    String a=join(m.getAnnotations()," ");
    String f=String.join(" ",m.getFlags().stream().map(Object::toString).toList());
    return (a+" "+f).trim();
  }
  static String plus(String x){return x.isEmpty()?"":x+" ";}
  static String types(List<?> x){return x.isEmpty()?"":"<"+join(x,", ")+">";}
  static long line(Tree t){
    long p=trees.getSourcePositions().getStartPosition(unit,t);
    return p<0?0:unit.getLineMap().getLineNumber(p);
  }
  static void print(String x){System.out.println(x);}
  static void cls(ClassTree c,String indent){
    String name=c.getSimpleName().toString();
    String key=switch(c.getKind()){case ANNOTATION_TYPE->"@interface";case ENUM->"enum";case INTERFACE->"interface";case RECORD->"record";default->"class";};
    String suffix=(c.getExtendsClause()==null?"":" extends "+flat(c.getExtendsClause()))+
      (c.getImplementsClause().isEmpty()?"":(c.getKind()==Tree.Kind.INTERFACE?" extends ":" implements ")+join(c.getImplementsClause(),", "))+
      (c.getPermitsClause().isEmpty()?"":" permits "+join(c.getPermitsClause(),", "));
    print(indent+"L"+line(c)+" "+plus(mods(c.getModifiers()))+key+" "+name+types(c.getTypeParameters())+suffix);
    for(Tree member:c.getMembers()){
      if(member instanceof ClassTree nested) cls(nested,indent+"  ");
      else if(member instanceof MethodTree m){
        String methodName=m.getName().contentEquals("<init>")?name:m.getName().toString();
        String params=join(m.getParameters(),", ");
        String signature=plus(mods(m.getModifiers()))+plus(types(m.getTypeParameters()))+
          (m.getReturnType()==null?"":plus(flat(m.getReturnType())))+methodName+"("+params+")"+
          (m.getThrows().isEmpty()?"":" throws "+join(m.getThrows(),", "))+
          (m.getDefaultValue()==null?"":" [default value]");
        print(indent+"  L"+line(m)+" "+signature+";");
      }else if(member instanceof VariableTree v){
        String kind=v.getType()==null?"":flat(v.getType())+" ";
        print(indent+"  L"+line(v)+" "+plus(mods(v.getModifiers()))+kind+v.getName()+
          (v.getInitializer()==null?"":" [initializer]")+";");
      }else if(member instanceof BlockTree b){
        print(indent+"  L"+line(b)+" "+(b.isStatic()?"static ":"")+"[initializer block]");
      }
    }
  }
  public static void main(String[] args)throws Exception{
    imports=Boolean.parseBoolean(args[0]);
    JavaCompiler compiler=ToolProvider.getSystemJavaCompiler();
    if(compiler==null)throw new IllegalStateException("Full JDK required");
    var files=new BufferedReader(new InputStreamReader(System.in,java.nio.charset.StandardCharsets.UTF_8)).lines().toList();
    DiagnosticCollector<JavaFileObject> dc=new DiagnosticCollector<>();
    try(var fm=compiler.getStandardFileManager(dc,Locale.ROOT,java.nio.charset.StandardCharsets.UTF_8)){
      var options=new ArrayList<String>(List.of("-proc:none"));
      if(args.length>1&&!args[1].isEmpty())options.addAll(List.of("--source",args[1]));
      JavacTask task=(JavacTask)compiler.getTask(null,fm,dc,options,null,fm.getJavaFileObjectsFromStrings(files));
      trees=Trees.instance(task);
      for(CompilationUnitTree u:task.parse()){
        unit=u;
        print("=== "+java.nio.file.Path.of(u.getSourceFile().toUri()).toString()+" ===");
        if(u.getPackageName()!=null)print("package "+u.getPackageName()+";");
        if(imports)for(ImportTree imp:u.getImports())print(flat(imp));
        for(Tree t:u.getTypeDecls())if(t instanceof ClassTree c)cls(c,"");
      }
      for(var d:dc.getDiagnostics()){
        if(d.getKind()==Diagnostic.Kind.ERROR)
          System.err.println("PARSE ERROR "+(d.getSource()==null?"":d.getSource().getName())+":"+d.getLineNumber()+" "+d.getMessage(Locale.ROOT));
      }
    }
  }
}
`;
  const java=opts['--java']||(process.env.JAVA_HOME?path.join(process.env.JAVA_HOME,'bin',process.platform==='win32'?'java.exe':'java'):'java');
  function launch(tempFile){
    return new Promise((resolve,reject)=>{
      const child=spawn(java,[tempFile,String(!!opts['--imports']),opts['--java-release']||''],{stdio:['pipe','pipe','pipe'],windowsHide:true});
      const stdout=[],stderr=[];
      child.stdout.on('data',x=>stdout.push(x));child.stderr.on('data',x=>stderr.push(x));
      child.on('error',reject);child.stdin.on('error',reject);
      child.on('close',code=>{const err=Buffer.concat(stderr).toString('utf8');if(code!==0)reject(Error('JDK outline failed: '+err));else resolve({text:Buffer.concat(stdout).toString('utf8'),err});});
      if(javaFiles.some(p=>/[\r\n]/.test(p))) {child.kill();reject(Error('Unsupported newline in a filename'));return;}
      child.stdin.end(javaFiles.join('\n')+'\n','utf8');
    });
  }
  const temp=await fs.mkdtemp(path.join(os.tmpdir(),'java-outline-'));
  let outline;
  try{
    const helperPath=path.join(temp,'JavaOutline.java');
    await fs.writeFile(helperPath,helper,'utf8');
    outline=await launch(helperPath);
  }finally{await fs.rm(temp,{recursive:true,force:true});}
  function relativeOutput(s){return s.replaceAll(root+path.sep,'').replaceAll(root.split(path.sep).join('/')+'/','');}
  const index=relativeOutput(outline.text);
  const parseErrors=relativeOutput(outline.err).trim();
  if(parseErrors)warnings.push(parseErrors);
  const chunks=[];
  for(const p of [...selected].sort()){
    let content=await read(p);
    if(p.endsWith('.java')&&!opts['--keep-format'])content=compactJava(content);
    chunks.push('=== '+relative(p)+' ===\n'+content.trimEnd()+'\n');
  }
  let log='';
  if(opts['--log']){
    const logPath=path.resolve(opts['--log']);
    const lines=(await read(logPath)).replace(/\x1b\[[0-?]*[ -/]*[@-~]/g,'').split(/\r?\n/);
    const errors=lines.filter(x=>/^\s*\[ERROR\]/.test(x));
    log=relativeOutput([...new Set(errors)].join('\n'))||'No [ERROR] line found; inspect original log.';
  }
  const inventory=[
    'PROJECT '+path.basename(root),
    'JAVA '+javaFiles.length+' | OTHER LISTED '+otherFiles.length+' | SELECTED SOURCE '+selected.size,
    '== JAVA ==',...javaFiles.map(relative),
    '== CONFIG / OTHER (names only) ==',...otherFiles.map(relative),
    '== EXCLUDED ==',...skipped,
    '== WARNINGS ==',...(warnings.length?warnings:['none']),
    'Review files before sharing. Signatures are syntactic; generated Lombok/MapStruct members are not expanded.'
  ].join('\n')+'\n';
  const reports=new Map([['00-project.txt',inventory],['01-signatures.txt',index]]);
  if(chunks.length)reports.set('02-selected-source.txt',chunks.join('\n'));
  if(opts['--log'])reports.set('03-compile-errors.txt',log+'\n');
  await fs.mkdir(out,{recursive:true});
  if(await fs.realpath(out)!==out)throw Error('Use a real output path (no symlink aliases).');
  // Preflight so an existing report never gets silently overwritten.
  for(const n of reportNames){
    try{
      const stat=await fs.lstat(path.join(out,n));
      if(!stat.isFile()||stat.isSymbolicLink())throw Error('Not a regular report file: '+n);
      if(!opts['--overwrite']&&reports.has(n))throw Error('Report already exists: '+n+' (use --overwrite)');
      if(opts['--overwrite']&&!reports.has(n))console.warn('Old report not refreshed: '+n+' (do not use it as current output)');
    }catch(e){if(e.code!=='ENOENT')throw e;}
  }
  for(const [name,value] of reports){
    await fs.writeFile(path.join(out,name),value,{encoding:'utf8',flag:opts['--overwrite']?'w':'wx'});
    console.log(name+' | '+value.split('\n').length+' lines | '+Buffer.byteLength(value)+' bytes');
  }
  if(warnings.length)console.warn('Warnings in 00-project.txt. Review incomplete outlines.');
  console.log('Done: '+out);
})().catch(e=>{console.error(e.message);process.exitCode=1;});





RetentionCase.java: 
@Column(name = "NEXT_RETRY_AT")
private Instant nextRetryAt;

ArchiveCase.java:
@Column(name = "NEXT_RETRY_AT")
private Instant nextRetryAt;

BCP_RETENTION_CASE
BCP_ARCHIVE_CASE

NEXT_RETRY_AT TIMESTAMP WITH TIME ZONE,

RetryProperties.java
Crée cette nouvelle classe dans le package de configuration.

import org.springframework.boot.context.properties.ConfigurationProperties;

import java.time.Duration;

@ConfigurationProperties(prefix = "retention.retry")
public record RetryProperties(

        Duration initialDelay,

        Duration maxDelay

) {

    public RetryProperties {

        if (initialDelay == null
                || initialDelay.isNegative()
                || initialDelay.isZero()) {

            throw new IllegalArgumentException(
                    "Initial retry delay must be positive"
            );
        }

        if (maxDelay == null
                || maxDelay.compareTo(initialDelay) < 0) {

            throw new IllegalArgumentException(
                    "Invalid maximum retry delay"
            );
        }
    }
}


RetentionConfiguration.java

Ajoute RetryProperties.class dans ton annotation existante :

@EnableConfigurationProperties({

        ImportProperties.class,

        ArchiveProperties.class,

        PurgeProperties.class,

        RetryProperties.class

})

application.yml:

retention:

  retry:
    initial-delay: 5m
    max-delay: 1h

  purge:
    max-attempts: 5

  archive:
    max-retries: 5


RetryPolicyService.java
Nouvelle classe commune utilisée par PurgeService et ArchiveService.

import lombok.RequiredArgsConstructor;
import org.springframework.stereotype.Service;

import java.time.Clock;
import java.time.Duration;
import java.time.Instant;

@Service
@RequiredArgsConstructor
public class RetryPolicyService {

    private final RetryProperties properties;

    private final Clock clock;

    public Instant calculateNextRetryAt(
            int attemptCount) {

        return clock.instant()
                .plus(calculateDelay(attemptCount));
    }

    public Duration calculateDelay(
            int attemptCount) {

        Duration delay = properties.initialDelay();

        for (int i = 1; i < attemptCount; i++) {

            if (delay.compareTo(
                    properties.maxDelay().dividedBy(2)) > 0) {

                return properties.maxDelay();
            }

            delay = delay.multipliedBy(2);
        }

        return delay.compareTo(properties.maxDelay()) > 0
                ? properties.maxDelay()
                : delay;
    }

    public boolean hasReachedMaxAttempts(
            int attemptCount,
            int maxAttempts) {

        return attemptCount >= maxAttempts;
    }
}


RetentionCaseRepository.java
Remplace la méthode findPurgeCandidates() que nous avons créée précédemment.

@Lock(LockModeType.PESSIMISTIC_WRITE)
@Query("""
    SELECT rc
    FROM RetentionCase rc
    WHERE rc.caseType IN :caseTypes
      AND rc.eligible = true
      AND (
          (
              rc.purgeStatus IN :statuses
              AND (
                  rc.nextRetryAt IS NULL
                  OR rc.nextRetryAt <= :now
              )
              AND (
                  rc.claimedAt IS NULL
                  OR rc.claimedAt < :expiredBefore
              )
          )
          OR
          (
              rc.purgeStatus = :inProgress
              AND rc.claimedAt < :expiredBefore
          )
      )
    ORDER BY rc.id
    """)
List<RetentionCase> findPurgeCandidates(

        @Param("caseTypes")
        Collection<CaseType> caseTypes,

        @Param("statuses")
        Collection<PurgeStatus> statuses,

        @Param("inProgress")
        PurgeStatus inProgress,

        @Param("now")
        Instant now,

        @Param("expiredBefore")
        Instant expiredBefore,

        Pageable pageable
);


CaseClaimService.java
Dans ta méthode générique claimPurge(), adapte l'appel au repository :

Instant now = clock.instant();

Instant expiredBefore =
        now.minus(Duration.ofMinutes(30));

List<RetentionCase> candidates =
        retentionCaseRepository.findPurgeCandidates(

                caseTypes,

                EnumSet.of(
                        PurgeStatus.READY,
                        PurgeStatus.ERROR_RETRYABLE
                ),

                PurgeStatus.IN_PROGRESS,

                now,

                expiredBefore,

                PageRequest.of(0, limit)
        );

Lors du claim de chaque case : 
retentionCase.setPurgeStatus(
        PurgeStatus.IN_PROGRESS
);

retentionCase.setClaimedBy(workerId);

retentionCase.setClaimedAt(now);

retentionCase.setNextRetryAt(null);

retentionCase.setUpdatedAt(now);

PurgeService.java: 

private final RetryPolicyService retryPolicyService;

Remplacer markTechnicalFailure()
Dans la méthode de gestion des erreurs techniques, utilise cette logique :

private void markTechnicalFailure(
        RetentionCase retentionCase,
        Exception exception) {

    int attemptCount =
            retentionCase.getPurgeAttemptCount() + 1;

    retentionCase.setPurgeAttemptCount(attemptCount);

    retentionCase.setLastError(exception.getMessage());

    if (retryPolicyService.hasReachedMaxAttempts(
            attemptCount,
            properties.maxAttempts())) {

        retentionCase.setPurgeStatus(
                PurgeStatus.ERROR_FINAL
        );

        retentionCase.setNextRetryAt(null);

    } else {

        retentionCase.setPurgeStatus(
                PurgeStatus.ERROR_RETRYABLE
        );

        retentionCase.setNextRetryAt(
                retryPolicyService.calculateNextRetryAt(
                        attemptCount
                )
        );
    }

    log.error(
            "Purge failed: reference={}, attempt={}, status={}",
            retentionCase.getCaseReference(),
            attemptCount,
            retentionCase.getPurgeStatus(),
            exception
    );
}

Dans markPurged()
Ajoute :
retentionCase.setNextRetryAt(null);
retentionCase.setLastError(null);

Dans markFinalFailure()
Ajoute également :

retentionCase.setNextRetryAt(null);

ArchiveCaseRepository.java:
Remplace la méthode findArchiveCandidates() :
@Lock(LockModeType.PESSIMISTIC_WRITE)
@Query("""
    SELECT ac
    FROM ArchiveCase ac
    WHERE (
        (
            ac.archiveStatus IN :statuses
            AND (
                ac.nextRetryAt IS NULL
                OR ac.nextRetryAt <= :now
            )
            AND (
                ac.claimedAt IS NULL
                OR ac.claimedAt < :expired
            )
        )
        OR
        (
            ac.archiveStatus = :inProgress
            AND ac.claimedAt < :expired
        )
    )
    ORDER BY ac.id
    """)
List<ArchiveCase> findArchiveCandidates(

        @Param("statuses")
        Collection<ArchiveStatus> statuses,

        @Param("inProgress")
        ArchiveStatus inProgress,

        @Param("now")
        Instant now,

        @Param("expired")
        Instant expired,

        Pageable pageable
);

Dans CaseClaimService.claimArchive(), ajoute le nouveau paramètre now :

List<ArchiveCase> candidates =
        archiveCaseRepository.findArchiveCandidates(

                EnumSet.of(
                        ArchiveStatus.PENDING,
                        ArchiveStatus.ERROR_RETRYABLE
                ),

                ArchiveStatus.IN_PROGRESS,

                now,

                expiredBefore,

                PageRequest.of(0, limit)
        );

        
ArchiveService.java:

private final RetryPolicyService retryPolicyService;

Dans la méthode existante de gestion des erreurs d'archivage, applique cette logique :

int attemptCount =
        archiveCase.getArchiveAttemptCount() + 1;

archiveCase.setArchiveAttemptCount(attemptCount);

archiveCase.setLastError(exception.getMessage());

if (retryPolicyService.hasReachedMaxAttempts(
        attemptCount,
        properties.maxRetries())) {

    archiveCase.setArchiveStatus(
            ArchiveStatus.ERROR_FINAL
    );

    archiveCase.setNextRetryAt(null);

} else {

    archiveCase.setArchiveStatus(
            ArchiveStatus.ERROR_RETRYABLE
    );

    archiveCase.setNextRetryAt(
            retryPolicyService.calculateNextRetryAt(
                    attemptCount
            )
    );
}

Lors d'un archivage confirmé avec succès :

archiveCase.setArchiveStatus(
        ArchiveStatus.ARCHIVED
);

archiveCase.setNextRetryAt(null);

archiveCase.setLastError(null);


ImportStatus.java:
public enum ImportStatus {

    IMPORTING,

    IMPORTED,

    DONE,

    DONE_WITH_ERRORS,

    REJECTED
}

RetentionImportRepository.java
Vérifie que tu disposes des méthodes suivantes :

Optional<RetentionImport> findByCaseTypeAndChecksum(
        CaseType caseType,
        String checksum
);

List<RetentionImport> findAllByStatus(
        ImportStatus status
);

FileImportPersistenceService.java
Méthode startImport()
Remplace la méthode existante par :

@Transactional(propagation = Propagation.REQUIRES_NEW)
public RetentionImport startImport(
        String fileName,
        String checksum,
        CaseType caseType,
        String workPath) {

    return importRepository
            .findByCaseTypeAndChecksum(caseType, checksum)
            .orElseGet(() -> {

                RetentionImport retentionImport =
                        RetentionImport.builder()
                                .filename(fileName)
                                .checksum(checksum)
                                .caseType(caseType)
                                .workPath(workPath)
                                .status(ImportStatus.IMPORTING)
                                .receivedAt(clock.instant())
                                .totalLines(0)
                                .importedLines(0)
                                .errorLines(0)
                                .build();

                return importRepository.save(retentionImport);
            });
}

Méthode completeImport()

@Transactional(propagation = Propagation.REQUIRES_NEW)
public void completeImport(
        Long importId,
        int totalLines,
        int importedLines,
        int errorLines) {

    RetentionImport retentionImport =
            importRepository.findById(importId)
                    .orElseThrow();

    if (retentionImport.getStatus()
            != ImportStatus.IMPORTING) {

        return;
    }

    retentionImport.setTotalLines(totalLines);

    retentionImport.setImportedLines(importedLines);

    retentionImport.setErrorLines(errorLines);

    retentionImport.setImportedAt(clock.instant());

    retentionImport.setErrorMessage(null);

    retentionImport.setStatus(ImportStatus.IMPORTED);

    importRepository.save(retentionImport);
}

Méthode markRetryableError()

@Transactional(propagation = Propagation.REQUIRES_NEW)
public void markRetryableError(
        Long importId,
        String errorMessage) {

    RetentionImport retentionImport =
            importRepository.findById(importId)
                    .orElseThrow();

    retentionImport.setErrorMessage(errorMessage);

    importRepository.save(retentionImport);
}

Méthode markDone()

@Transactional(propagation = Propagation.REQUIRES_NEW)
public void markDone(
        Long importId,
        String donePath) {

    RetentionImport retentionImport =
            importRepository.findById(importId)
                    .orElseThrow();

    if (retentionImport.getStatus()
            != ImportStatus.IMPORTED) {

        return;
    }

    retentionImport.setDonePath(donePath);

    retentionImport.setFinishedAt(clock.instant());

    retentionImport.setErrorMessage(null);

    retentionImport.setStatus(
            retentionImport.getErrorLines() > 0
                    ? ImportStatus.DONE_WITH_ERRORS
                    : ImportStatus.DONE
    );

    importRepository.save(retentionImport);
}


FileImportService.java — correction des compteurs
Dans la boucle de traitement de ton fichier CSV, utilise cette logique :
int importedLines = 0;

for (String businessReference : references) {

    caseDiscoveryService.discover(
            caseType,
            businessReference
    );

    importedLines++;
}

Même si discover() retourne zéro nouvelle case insérée, la référence peut avoir été correctement traitée.

Il ne faut donc pas faire :

importedLines += caseDiscoveryService.discover(
        caseType,
        businessReference
);

CaseDiscoveryService.java
La méthode discover() doit rester relativement simple.

public int discover(
        CaseType caseType,
        String businessReference) {

    if (caseType == null || !caseType.isFileBased()) {

        throw new IllegalArgumentException(
                "Unsupported case type: " + caseType
        );
    }

    if (businessReference == null
            || businessReference.isBlank()) {

        throw new IllegalArgumentException(
                "Business reference must not be empty"
        );
    }

    List<CaseInfo> cases =
            amxClient.findCasesByBusinessReference(
                    caseType,
                    businessReference
            );

    if (cases == null) {

        throw new IllegalStateException(
                "Invalid AMX search response"
        );
    }

    return persistenceService.saveCases(
            caseType,
            businessReference,
            cases
    );
}

Ne mets pas de try/catch qui retourne zéro en cas d'erreur AMX.

Une exception technique doit remonter jusqu'à FileImportService pour empêcher la finalisation du fichier.

Une liste vide valide signifie qu'AMX n'a trouvé aucune case. Elle ne signifie pas qu'AMX est indisponible. Il reste à confirmer avec le métier si une référence sans résultat doit être considérée comme traitée ou comme une anomalie.

Méthode resolveDonePath()
Dans FileImportService :

private Path resolveDonePath(
        RetentionImport retentionImport) {

    String targetName =
            retentionImport.getId()
                    + "_"
                    + retentionImport.getFilename();

    return done.resolve(targetName);
}

data/
├── input/
│   └── PAYOUT_CONTRACT_20261226.csv
├── work/
└── done/
    └── 125_PAYOUT_CONTRACT_20261226.csv

L'identifiant de l'import garantit un nom stable et unique.
Méthode finishPhysicalMove()
Adapte ta méthode existante en suivant cette logique :

private void finishPhysicalMove(
        RetentionImport retentionImport)
        throws IOException {

    Path source =
            Path.of(retentionImport.getWorkPath());

    Path target =
            resolveDonePath(retentionImport);

    if (Files.exists(target)) {

        if (!retentionImport.getChecksum()
                .equals(calculateChecksum(target))) {

            throw new IOException(
                    "Destination file checksum mismatch: "
                            + target
            );
        }

        if (Files.exists(source)) {

            if (!retentionImport.getChecksum()
                    .equals(calculateChecksum(source))) {

                throw new IOException(
                        "Source file checksum mismatch: "
                                + source
                );
            }

            Files.delete(source);
        }

    } else {

        if (!Files.exists(source)) {

            throw new IOException(
                    "Import file not found: " + source
            );
        }

        if (!retentionImport.getChecksum()
                .equals(calculateChecksum(source))) {

            throw new IOException(
                    "Source file checksum mismatch: "
                            + source
            );
        }

        Files.move(
                source,
                target,
                StandardCopyOption.ATOMIC_MOVE
        );
    }

    persistenceService.markDone(
            retentionImport.getId(),
            target.toString()
    );
}

import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;

Dans FileImportPersistenceService, ajoute :

@Transactional(readOnly = true)
public List<RetentionImport> findPendingFinalization() {

    return importRepository.findAllByStatus(
            ImportStatus.IMPORTED
    );
}

Dans FileImportService, ajoute :

private void reconcileImportedFiles() {

    List<RetentionImport> imports =
            persistenceService.findPendingFinalization();

    for (RetentionImport retentionImport : imports) {

        try {

            finishPhysicalMove(retentionImport);

        } catch (Exception exception) {

            persistenceService.markRetryableError(
                    retentionImport.getId(),
                    exception.getMessage()
            );

            log.error(
                    "Unable to finalize import: {}",
                    retentionImport.getId(),
                    exception
            );
        }
    }
}

Dans ta méthode importAvailableFiles(), appelle cette nouvelle méthode après la création des répertoires, mais avant le contrôle d'admission des nouveaux fichiers :

reconcileImportedFiles();

L'ordre de traitement devient :

1. Ensure directories exist
2. Reconcile IMPORTED files
3. Resume existing WORK files
4. Check import admission
5. Process new INPUT files

Il ne faut plus supprimer immédiatement les cases ayant le statut PURGED.

Dans l'ancienne implémentation de PurgeReportService, nous avions une instruction similaire à :

retentionCaseRepository.deleteByPurgeStatus(
        PurgeStatus.PURGED
);

Si elle existe encore, supprime-la.

En conservant les cases purgées, nous conservons également leur clé d'idempotence.

Nous pourrons mettre en place un job de nettoyage indépendant ultérieurement. Sa durée de conservation devra tenir compte des fichiers susceptibles d'être rejoués.

PurgeReportRepository.java
Vérifie que tu disposes toujours des deux méthodes suivantes :

Optional<PurgeCycleEntity>
findFirstByPurgeEndTimeIsNullOrderByPurgeStartTimeDesc();

boolean existsByPurgeEndTimeIsNull();

Ajoute cette méthode pour récupérer tous les cycles non finalisés :

List<PurgeCycleEntity>
findAllByPurgeEndTimeIsNullOrderByPurgeStartTimeAsc();

Cela permet de gérer également une éventuelle anomalie historique avec plusieurs cycles ouverts.


PurgeReportService.java
Ajouter hasOpenCycle()

@Transactional(readOnly = true)
public boolean hasOpenCycle() {

    return purgeReportRepository
            .existsByPurgeEndTimeIsNull();
}

Adapter finalizeReport()
Nous allons rendre la méthode idempotente.

Si aucun cycle n'est ouvert, il n'est pas nécessaire de lever une exception.

@Transactional
public void finalizeReport() {

    Optional<PurgeCycleEntity> optionalReport =
            purgeReportRepository
                    .findFirstByPurgeEndTimeIsNullOrderByPurgeStartTimeDesc();

    if (optionalReport.isEmpty()) {

        log.info("No open purge cycle to finalize");

        return;
    }

    finalizeCycle(
            optionalReport.get(),
            clock.instant()
    );
}

Ajouter finalizeCycle()
Cette méthode contient la logique de finalisation que nous avions précédemment placée directement dans finalizeReport().

private void finalizeCycle(
        PurgeCycleEntity report,
        Instant endInstant) {

    ZoneId zone = ZoneId.of("Europe/Paris");

    Instant startInstant = report
            .getPurgeStartTime()
            .atZone(zone)
            .toInstant();

    LocalDateTime endTime =
            LocalDateTime.ofInstant(endInstant, zone);

    List<CaseTypeCount> purgedCounts =
            retentionCaseRepository.countPurgedByCaseType(
                    PurgeStatus.PURGED,
                    startInstant,
                    endInstant
            );

    List<CaseTypeCount> errorCounts =
            retentionCaseRepository.countErrorsByCaseType(
                    EnumSet.of(
                            PurgeStatus.ERROR_RETRYABLE,
                            PurgeStatus.ERROR_FINAL
                    ),
                    startInstant,
                    endInstant
            );

    for (CaseType type : CaseType.values()) {

        report.setPurgedCount(type, 0L);
        report.setErrorCount(type, 0L);
    }

    purgedCounts.forEach(count ->
            report.setPurgedCount(
                    count.getCaseType(),
                    count.getTotal()
            )
    );

    errorCounts.forEach(count ->
            report.setErrorCount(
                    count.getCaseType(),
                    count.getTotal()
            )
    );

    report.setPurgeEndTime(endTime);

    purgeReportRepository.save(report);

    log.info(
            "Purge cycle finalized: cycleNumber={}",
            report.getCycleNumber()
    );
}


Ajouter recoverInterruptedCycle()
@Transactional
public void recoverInterruptedCycle() {

    List<PurgeCycleEntity> openCycles =
            purgeReportRepository
                    .findAllByPurgeEndTimeIsNullOrderByPurgeStartTimeAsc();

    if (openCycles.isEmpty()) {
        return;
    }

    if (openCycles.size() > 1) {

        throw new IllegalStateException(
                "Multiple open purge cycles detected"
        );
    }

    PurgeCycleEntity report = openCycles.getFirst();

    log.warn(
            "Recovering interrupted purge cycle: {}",
            report.getCycleNumber()
    );

    finalizeCycle(report, clock.instant());
}

Ajouter un statut au cycle
Je recommande de distinguer un cycle terminé normalement d'un cycle interrompu.
PurgeCycleStatus.java

public enum PurgeCycleStatus {

    RUNNING,

    COMPLETED,

    INTERRUPTED,

    FAILED
}

PurgeCycleEntity.java
Ajoute :

@Enumerated(EnumType.STRING)
@Column(name = "STATUS", nullable = false)
private PurgeCycleStatus status;

Tu peux également ajouter un message d'erreur :

@Column(name = "ERROR_MESSAGE", length = 4000)
private String errorMessage;

Script SQL Oracle
Puisque nous partons de zéro, ajoute directement ces colonnes dans le CREATE TABLE BCP_PURGE_REPORT.

STATUS VARCHAR2(30) DEFAULT 'RUNNING' NOT NULL,

ERROR_MESSAGE VARCHAR2(4000),

CONSTRAINT CK_BCP_PURGE_CYCLE_STATUS
    CHECK (STATUS IN (
        'RUNNING',
        'COMPLETED',
        'INTERRUPTED',
        'FAILED'
    ))

Dans startReport()
Ajoute lors de la construction de l'entité :

.status(PurgeCycleStatus.RUNNING)

Dans finalizeReport()
Avant l'appel à finalizeCycle() :

PurgeCycleEntity report = optionalReport.get();

report.setStatus(PurgeCycleStatus.COMPLETED);

finalizeCycle(report, clock.instant());

Dans recoverInterruptedCycle()
Avant l'appel à finalizeCycle() :

report.setStatus(PurgeCycleStatus.INTERRUPTED);

report.setErrorMessage(
        "Cycle interrupted before normal finalization"
);

finalizeCycle(report, clock.instant());

PurgeCycleService.java
Nous allons centraliser le calcul de la fenêtre métier pour éviter les problèmes liés au passage à minuit.
Ajouter getBusinessDate()

public LocalDate getBusinessDate(
        LocalDateTime timestamp) {

    LocalTime start =
            properties.start();

    LocalTime stop =
            properties.stopNewWork();

    boolean crossesMidnight =
            stop.isBefore(start);

    if (crossesMidnight
            && timestamp.toLocalTime().isBefore(stop)) {

        return timestamp.toLocalDate().minusDays(1);
    }

    return timestamp.toLocalDate();
}

Ajouter getWindowForBusinessDate()

public LocalDateTimeDTO getWindowForBusinessDate(
        LocalDate businessDate) {

    LocalTime start = properties.start();

    LocalTime stop = properties.stopNewWork();

    LocalDateTime startDateTime =
            businessDate.atTime(start);

    LocalDateTime endDateTime =
            businessDate.atTime(stop);

    if (stop.isBefore(start)) {

        endDateTime = endDateTime.plusDays(1);
    }

    return new LocalDateTimeDTO(
            startDateTime,
            endDateTime
    );
}

Remplacer getPurgeWindowDateTime()
Si cette méthode existe toujours dans ta classe :

public LocalDateTimeDTO getPurgeWindowDateTime(
        LocalDateTime launchDateTime) {

    LocalDate businessDate =
            getBusinessDate(launchDateTime);

    return getWindowForBusinessDate(businessDate);
}

Vérifie simplement le nom de ta variable properties et le constructeur de LocalDateTimeDTO.

Exemple de fonctionnement
Date de lancement du cycle	Date métier
26/12 à 18h00	26/12
26/12 à 23h50	26/12
27/12 à 00h30	26/12
27/12 à 01h30	26/12
27/12 à 18h00	27/12

Cette méthode est destinée aux cycles démarrés pendant la fenêtre autorisée. Pour la notification après fermeture, il faut transmettre explicitement la date métier de la nuit à reporter.

BatchScheduler.java
Ajoute les dépendances suivantes si elles ne sont pas déjà présentes :

private final PurgeReportService purgeReportService;

private final ProcessingWindowService windowService;

Ajouter une protection locale

private final AtomicBoolean purgeCycleRunning =
        new AtomicBoolean(false);

Import : import java.util.concurrent.atomic.AtomicBoolean;

Remplacer runPurgeCycle()
Conserve ton annotation @Scheduled actuelle.

public void runPurgeCycle() {

    if (!purgeCycleRunning.compareAndSet(false, true)) {

        log.info("A purge cycle is already running");

        return;
    }

    boolean reportStarted = false;

    try {

        purgeReportService.recoverInterruptedCycle();

        if (!windowService.canTakeNewWork()) {

            log.info("Outside purge processing window");

            return;
        }

        run(purgeReportInitJob, "purge-report-init");

        reportStarted = true;

        run(filePurgeJob, "file-purge");

        if (windowService.canTakeNewWork()) {

            run(tbcJob, "automatic-purge");
        }

    } catch (Exception exception) {

        log.error("Purge cycle failed", exception);

    } finally {

        try {

            if (reportStarted) {

                run(
                        purgeReportFinalizeJob,
                        "purge-report-finalize"
                );
            }

        } catch (Exception exception) {

            log.error(
                    "Unable to finalize purge cycle",
                    exception
            );

        } finally {

            purgeCycleRunning.set(false);
        }
    }
}

Tu peux conserver le nom tbcJob pour limiter les modifications, même si ce job traite maintenant également PAYOUT_PROPOSAL.

8. Correction importante de run()
Spring Batch peut retourner un JobExecution avec le statut FAILED sans nécessairement lever une exception.

Il faut donc vérifier explicitement le résultat.

Dans ta méthode existante run(Job job, String trigger), adapte le lancement du job :

private void run(
        Job job,
        String trigger) throws Exception {

    JobParameters parameters =
            new JobParametersBuilder()
                    .addString("trigger", trigger)
                    .addString(
                            "executionId",
                            UUID.randomUUID().toString()
                    )
                    .toJobParameters();

    JobExecution execution =
            launcher.run(job, parameters);

    if (execution.getStatus() != BatchStatus.COMPLETED) {

        throw new IllegalStateException(
                "Job " + job.getName()
                        + " finished with status "
                        + execution.getStatus()
        );
    }
}

Protection contre plusieurs cycles ouverts en Oracle
Puisque nous partons d'une nouvelle base, nous pouvons ajouter un index unique fonctionnel.

CREATE UNIQUE INDEX UK_BCP_ONE_OPEN_CYCLE
ON BCP_PURGE_REPORT (
    CASE
        WHEN PURGE_END_TIME IS NULL THEN 1
        ELSE NULL
    END
);

Je recommande une notification après la fermeture de la fenêtre, par exemple à 02h30, avec vérification qu'aucun cycle n'est encore ouvert.

retention:
  cron:
    purge-notification: "0 30 2 * * *"

CleanupProperties.java
Crée cette classe dans ton package de configuration.

import org.springframework.boot.context.properties.ConfigurationProperties;

@ConfigurationProperties(prefix = "retention.cleanup")
public record CleanupProperties(

        boolean enabled,

        boolean reportCleanupEnabled,

        boolean fileCleanupEnabled,

        int reportRetentionDays,

        int doneFileRetentionDays

) {

    public CleanupProperties {

        if (reportRetentionDays <= 0) {

            throw new IllegalArgumentException(
                    "Report retention must be positive"
            );
        }

        if (doneFileRetentionDays <= 0) {

            throw new IllegalArgumentException(
                    "File retention must be positive"
            );


            
        }
    }
}

4. RetentionConfiguration.java
Ajoute simplement :

CleanupProperties.class

Dans ton annotation @EnableConfigurationProperties existante.
5. application.yml
Ajoute les propriétés suivantes dans ton bloc retention.

retention:

  cleanup:
    enabled: false
    report-cleanup-enabled: false
    file-cleanup-enabled: false
    report-retention-days: 365
    done-file-retention-days: 90

  cron:
    cleanup: "0 0 12 * * *"

Je propose de lancer le nettoyage à midi, en dehors de la fenêtre de purge de 18h00 à 01h45.

Le nettoyage est désactivé par défaut pour permettre sa validation avant activation en production.

PurgeReportRepository.java
Ajoute cette méthode pour supprimer uniquement les anciens rapports finalisés.

@Modifying
@Query("""
    DELETE FROM PurgeCycleEntity report
    WHERE report.purgeEndTime IS NOT NULL
      AND report.purgeEndTime < :cutoff
      AND report.status = :status
    """)
int deleteOldCompletedReports(

        @Param("cutoff")
        LocalDateTime cutoff,

        @Param("status")
        PurgeCycleStatus status
);

RetentionImportRepository.java
Ajoute cette méthode :

List<RetentionImport>
findAllByStatusAndFinishedAtBeforeAndDonePathIsNotNull(
        ImportStatus status,
        Instant cutoff
);

RetentionCleanupPersistenceService.java
Cette classe gère les opérations transactionnelles de nettoyage.

import lombok.RequiredArgsConstructor;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.time.Instant;
import java.time.LocalDateTime;
import java.util.List;

@Service
@RequiredArgsConstructor
public class RetentionCleanupPersistenceService {

    private final PurgeReportRepository purgeReportRepository;

    private final RetentionImportRepository importRepository;

    @Transactional
    public int deleteOldReports(LocalDateTime cutoff) {

        return purgeReportRepository.deleteOldCompletedReports(
                cutoff,
                PurgeCycleStatus.COMPLETED
        );
    }

    @Transactional(readOnly = true)
    public List<RetentionImport> findOldDoneFiles(
            Instant cutoff) {

        return importRepository
                .findAllByStatusAndFinishedAtBeforeAndDonePathIsNotNull(
                        ImportStatus.DONE,
                        cutoff
                );
    }

    @Transactional
    public void clearDonePath(Long importId) {

        RetentionImport retentionImport =
                importRepository.findById(importId)
                        .orElseThrow();

        if (retentionImport.getStatus() != ImportStatus.DONE) {
            return;
        }

        retentionImport.setDonePath(null);

        importRepository.save(retentionImport);
    }
}

RetentionCleanupService.java
Voici la classe principale.

import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;

import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Service;

import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.time.Clock;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneId;
import java.time.temporal.ChronoUnit;
import java.util.List;

@Slf4j
@Service
@RequiredArgsConstructor
public class RetentionCleanupService {

    private final CleanupProperties properties;

    private final RetentionCleanupPersistenceService persistenceService;

    private final Clock clock;

    @Value("${retention.files.done:./data/done}")
    private Path doneDirectory;

    @Value("${retention.window.zone:Europe/Paris}")
    private String zone;

    public void cleanup() {

        if (!properties.enabled()) {

            log.debug("Retention cleanup is disabled");

            return;
        }

        log.info("Starting retention cleanup");

        if (properties.reportCleanupEnabled()) {

            try {

                cleanupReports();

            } catch (Exception exception) {

                log.error(
                        "Report cleanup failed",
                        exception
                );
            }
        }

        if (properties.fileCleanupEnabled()) {

            try {

                cleanupDoneFiles();

            } catch (Exception exception) {

                log.error(
                        "File cleanup failed",
                        exception
                );
            }
        }

        log.info("Retention cleanup completed");
    }

    private void cleanupReports() {

        LocalDateTime cutoff = LocalDateTime
                .ofInstant(
                        clock.instant(),
                        ZoneId.of(zone)
                )
                .minusDays(
                        properties.reportRetentionDays()
                );

        int deleted =
                persistenceService.deleteOldReports(cutoff);

        log.info(
                "Old purge reports deleted: {}",
                deleted
        );
    }

    private void cleanupDoneFiles() throws IOException {

        Instant cutoff = clock.instant()
                .minus(
                        properties.doneFileRetentionDays(),
                        ChronoUnit.DAYS
                );

        List<RetentionImport> imports =
                persistenceService.findOldDoneFiles(cutoff);

        Path root = doneDirectory.toRealPath();

        int deleted = 0;

        for (RetentionImport retentionImport : imports) {

            try {

                Path path = Path.of(
                        retentionImport.getDonePath()
                ).toAbsolutePath().normalize();

                validatePath(root, path);

                if (Files.deleteIfExists(path)) {

                    deleted++;

                    log.info(
                            "Old import file deleted: {}",
                            path
                    );
                }

                persistenceService.clearDonePath(
                        retentionImport.getId()
                );

            } catch (Exception exception) {

                log.error(
                        "Unable to clean import: {}",
                        retentionImport.getId(),
                        exception
                );
            }
        }

        log.info(
                "Old import files deleted: {}",
                deleted
        );
    }

    private void validatePath(
            Path root,
            Path path) throws IOException {

        if (!path.startsWith(root)
                || path.equals(root)) {

            throw new IOException(
                    "Invalid cleanup path: " + path
            );
        }

        if (Files.isSymbolicLink(path)) {

            throw new IOException(
                    "Symbolic links are not allowed: " + path
            );
        }

        if (!path.getParent().toRealPath().equals(root)) {

            throw new IOException(
                    "File is outside the DONE directory"
            );
        }

        if (Files.exists(path)
                && !Files.isRegularFile(path)) {

            throw new IOException(
                    "Cleanup target is not a regular file"
            );
        }
    }
}

BatchScheduler.java
Ajoute la dépendance :

private final RetentionCleanupService cleanupService;

Si ton constructeur est déclaré manuellement, ajoute également cette dépendance au constructeur.

Puis ajoute la méthode :

@Scheduled(
        cron = "${retention.cron.cleanup:0 0 12 * * *}",
        zone = "${retention.window.zone:Europe/Paris}"
)
public void runCleanup() {

    cleanupService.cleanup();
}

12. Modifications SQL
Aucune nouvelle table ni nouvelle colonne n'est nécessaire.

Tu peux éventuellement ajouter ces deux index pour optimiser le nettoyage :
CREATE INDEX IX_BCP_IMPORT_CLEANUP
ON BCP_RETENTION_IMPORT (
    STATUS,
    FINISHED_AT
);


CREATE INDEX IX_BCP_REPORT_CLEANUP
ON BCP_PURGE_REPORT (
    STATUS,
    PURGE_END_TIME
);


13. Ce que nous ne devons pas supprimer automatiquement
Pour le moment, ne crée aucune méthode de nettoyage automatique pour :
retentionCaseRepository.deleteByPurgeStatus(...);

archiveCaseRepository.deleteByArchiveStatus(...);

importRepository.deleteByStatus(...);

2. ArchiveStatus.java
Conserve les statuts existants.

public enum ArchiveStatus {

    NOT_REQUIRED,

    PENDING,

    IN_PROGRESS,

    REQUESTED,

    ARCHIVED,

    ERROR_RETRYABLE,

    ERROR_FINAL
}

ArchiveSource.java
Aucune modification nécessaire.

public enum ArchiveSource {

    JMS,

    PURGE
}

ArchiveCaseService.java
Nous allons mutualiser la création et la récupération des demandes d'archivage.
Remplacer getOrCreateForPurge()
Conserve la signature actuelle avec String caseType.

@Transactional
public ArchiveCase getOrCreateForPurge(
        String caseReference,
        String caseType) {

    return getOrCreate(
            caseReference,
            caseType,
            ArchiveSource.PURGE
    );
}

Adapter registerFromJms()

@Transactional
public ArchiveCase registerFromJms(
        String caseReference,
        String caseType,
        String jmsMessageId) {

    ArchiveCase archiveCase = getOrCreate(
            caseReference,
            caseType,
            ArchiveSource.JMS
    );

    log.info(
            "JMS archive registered: reference={}, type={}, messageId={}, status={}",
            caseReference,
            caseType,
            jmsMessageId,
            archiveCase.getArchiveStatus()
    );

    return archiveCase;
}

Si ta méthode actuelle enregistre également le jmsMessageId dans un champ dédié, conserve ce comportement.
Ajouter getOrCreate()

private ArchiveCase getOrCreate(
        String caseReference,
        String caseType,
        ArchiveSource source) {

    if (caseReference == null
            || caseReference.isBlank()) {

        throw new IllegalArgumentException(
                "Case reference is required"
        );
    }

    if (caseType == null
            || caseType.isBlank()) {

        throw new IllegalArgumentException(
                "Case type is required"
        );
    }

    return archiveCaseRepository
            .findByCaseReferenceAndCaseType(
                    caseReference,
                    caseType
            )
            .orElseGet(() -> {

                Instant now = clock.instant();

                ArchiveCase archiveCase =
                        ArchiveCase.builder()
                                .caseReference(caseReference)
                                .caseType(caseType)
                                .source(source)
                                .archiveStatus(
                                        ArchiveStatus.PENDING)
                                .archiveAttemptCount(0)
                                .createdAt(now)
                                .updatedAt(now)
                                .build();

                return archiveCaseRepository.save(
                        archiveCase
                );
            });
}

Il faut donc utiliser une représentation commune du type technique d'archivage.

Je recommande d'ajouter une classe dédiée.
ArchiveCaseTypeResolver.java

import org.springframework.stereotype.Component;

@Component
public class ArchiveCaseTypeResolver {

    public String resolveForPurge(CaseType caseType) {

        if (caseType == null) {

            throw new IllegalArgumentException(
                    "Case type is required"
            );
        }

        return switch (caseType) {

            case PAYOUT_CONTRACT ->
                    resolvePayoutContractType();

            case CS_CONTRACT ->
                    resolveCsContractType();

            case TBC, PAYOUT_PROPOSAL ->
                    throw new IllegalArgumentException(
                            "Archive is not required for "
                                    + caseType
                    );
        };
    }

    private String resolvePayoutContractType() {

        throw new UnsupportedOperationException(
                "Payout Contract archive type not configured"
        );
    }

    private String resolveCsContractType() {

        throw new UnsupportedOperationException(
                "CS Contract archive type not configured"
        );
    }
}

FileImportPersistenceService.java
Ajoute la dépendance :

private final ArchiveCaseTypeResolver archiveCaseTypeResolver;

Dans ta méthode saveCases(), remplace la partie qui récupère l'archivage.
Ancienne version
ArchiveCase archiveCase =
        archiveCaseService.getOrCreateForPurge(
                caseInfo.caseReference(),
                caseType.name()
        );


Nouvelle version
String archiveCaseType =
        archiveCaseTypeResolver.resolveForPurge(
                caseType
        );

ArchiveCase archiveCase =
        archiveCaseService.getOrCreateForPurge(
                caseInfo.caseReference(),
                archiveCaseType
        );

PurgeStatus purgeStatus =
        archiveCase.getArchiveStatus()
                == ArchiveStatus.ARCHIVED

                ? PurgeStatus.READY

                : PurgeStatus.BLOCKED;


Puis conserve ces attributs dans ton builder :
.archiveCase(archiveCase)
.purgeStatus(purgeStatus)


Cela permet de réutiliser directement un archivage précédemment effectué via JMS.
7. ArchiveService.java
Nous devons maintenant distinguer deux opérations :
- Envoyer une demande d'archivage.
- Confirmer que l'archivage a réellement été effectué.
Dans ta méthode process(), il ne faut pas systématiquement faire :
archive(archiveCase);

markArchived(archiveCase);


Si GED confirme uniquement la réception de la demande, ce comportement est incorrect.
Ajouter markRequested()

private void markRequested(
        ArchiveCase archiveCase,
        String correlationId) {

    if (correlationId == null
            || correlationId.isBlank()) {

        throw new IllegalArgumentException(
                "Archive correlation ID is required"
        );
    }

    archiveCase.setArchiveStatus(
            ArchiveStatus.REQUESTED
    );

    archiveCase.setArchiveCorrelationId(
            correlationId
    );

    archiveCase.setNextRetryAt(null);

    archiveCase.setLastError(null);

    archiveCase.setClaimedBy(null);

    archiveCase.setClaimedAt(null);

    archiveCase.setUpdatedAt(clock.instant());
}

Adapter markArchived()
private void markArchived(
        ArchiveCase archiveCase) {

    archiveCase.setArchiveStatus(
            ArchiveStatus.ARCHIVED
    );

    archiveCase.setArchiveDate(clock.instant());

    archiveCase.setNextRetryAt(null);

    archiveCase.setLastError(null);

    archiveCase.setClaimedBy(null);

    archiveCase.setClaimedAt(null);

    archiveCase.setUpdatedAt(clock.instant());
}


La méthode markArchived() ne doit être appelée qu'après confirmation réelle du succès.
8. ArchiveCaseRepository.java
Ajoute une méthode pour retrouver une demande à partir de son identifiant de corrélation GED.
Optional<ArchiveCase> findByArchiveCorrelationId(
        String archiveCorrelationId
);


Ajoute également une méthode avec verrouillage pour traiter les confirmations concurrentes.
@Lock(LockModeType.PESSIMISTIC_WRITE)
@Query("""
    SELECT ac
    FROM ArchiveCase ac
    WHERE ac.archiveCorrelationId = :correlationId
    """)
Optional<ArchiveCase> findForConfirmation(

        @Param("correlationId")
        String correlationId
);


Imports nécessaires :
import jakarta.persistence.LockModeType;
import org.springframework.data.jpa.repository.Lock;
import org.springframework.data.jpa.repository.Query;
import org.springframework.data.repository.query.Param;


9. ArchiveConfirmationService.java
Crée cette nouvelle classe uniquement si GED utilise un mécanisme de confirmation asynchrone.
@Slf4j
@Service
@RequiredArgsConstructor
public class ArchiveConfirmationService {

    private final ArchiveCaseRepository archiveCaseRepository;

    private final Clock clock;

    @Transactional
    public void confirmSuccess(String correlationId) {

        ArchiveCase archiveCase =
                archiveCaseRepository
                        .findForConfirmation(correlationId)
                        .orElseThrow(() ->
                                new IllegalStateException(
                                        "Archive not found: "
                                                + correlationId
                                )
                        );

        if (archiveCase.getArchiveStatus()
                == ArchiveStatus.ARCHIVED) {

            log.info(
                    "Archive already confirmed: {}",
                    correlationId
            );

            return;
        }

        if (archiveCase.getArchiveStatus()
                != ArchiveStatus.REQUESTED) {

            throw new IllegalStateException(
                    "Unexpected archive status: "
                            + archiveCase.getArchiveStatus()
            );
        }

        Instant now = clock.instant();

        archiveCase.setArchiveStatus(
                ArchiveStatus.ARCHIVED
        );

        archiveCase.setArchiveDate(now);

        archiveCase.setUpdatedAt(now);

        archiveCase.setLastError(null);

        archiveCase.setNextRetryAt(null);

        archiveCase.setClaimedBy(null);

        archiveCase.setClaimedAt(null);

        archiveCaseRepository.save(archiveCase);

        log.info(
                "Archive successfully confirmed: {}",
                correlationId
        );
    }
}


Cette méthode est idempotente : si GED envoie plusieurs fois la même confirmation de succès, l'archivage reste ARCHIVED.

Il faudra également prévoir le traitement des confirmations négatives et des demandes REQUESTED qui ne reçoivent jamais de réponse.
10. PurgePreparationService.java
Cette classe doit rester très simple. Elle sert uniquement à débloquer les cases dont l'archivage est terminé.
@Slf4j
@Service
@RequiredArgsConstructor
public class PurgePreparationService {

    private final RetentionCaseRepository repository;

    private final Clock clock;

    @Transactional
    public int releaseArchivedCases() {

        int released =
                repository.releaseArchivedCasesForPurge(

                        PurgeStatus.BLOCKED,

                        PurgeStatus.READY,

                        ArchiveStatus.ARCHIVED,

                        clock.instant()
                );

        log.info(
                "Archived cases released for purge: {}",
                released
        );

        return released;
    }
}


11. RetentionCaseRepository.java
Remplace ou vérifie ta méthode releaseArchivedCasesForPurge().
@Modifying(
        clearAutomatically = true,
        flushAutomatically = true
)
@Query("""
    UPDATE RetentionCase rc
    SET rc.purgeStatus = :ready,
        rc.updatedAt = :now,
        rc.version = rc.version + 1
    WHERE rc.purgeStatus = :blocked
      AND rc.eligible = true
      AND rc.archiveCase.id IN (
          SELECT ac.id
          FROM ArchiveCase ac
          WHERE ac.archiveStatus = :archived
      )
    """)
int releaseArchivedCasesForPurge(

        @Param("blocked")
        PurgeStatus blocked,

        @Param("ready")
        PurgeStatus ready,

        @Param("archived")
        ArchiveStatus archived,

        @Param("now")
        Instant now
);


J'utilise une sous-requête pour éviter les jointures implicites dans une instruction JPQL UPDATE.

J'incrémente également la version, puisque les mises à jour JPQL en masse ne déclenchent pas automatiquement le mécanisme de versionnement JPA.
12. FilePurgeTasklet.java
Ajoute cette dépendance :
private final PurgePreparationService preparationService;


Dans la méthode execute(), juste avant le claim des cases à purger, ajoute :
preparationService.releaseArchivedCases();


L'ordre de traitement devient :
if (!windowService.canTakeNewWork()) {

    return RepeatStatus.FINISHED;
}

preparationService.releaseArchivedCases();

String workerId = UUID.randomUUID().toString();

List<Long> caseIds =
        claimService.claimFilePurge(
                pageSize,
                workerId
        );


Conserve le reste de ton implémentation.

Dans JobsConfig.java, ajoute également PurgePreparationService au constructeur de FilePurgeTasklet.

Cela permet de débloquer les contrats archivés à chaque passage du tasklet, sans créer un job Spring Batch supplémentaire.
13. Modification du script SQL Oracle
Si GED fournit un identifiant de corrélation unique par demande, ajoute cette contrainte dans la création de BCP_ARCHIVE_CASE.
CONSTRAINT UK_BCP_ARCHIVE_CORRELATION
    UNIQUE (ARCHIVE_CORRELATION_ID)


Oracle autorise plusieurs valeurs NULL dans cette contrainte unique.

Nous pourrons donc retrouver efficacement une demande d'archivage à partir de sa confirmation GED.

Cette contrainte n'est applicable que si l'identifiant de corrélation est effectivement unique pour chaque case, et non partagé entre plusieurs cases d'un même lot.
