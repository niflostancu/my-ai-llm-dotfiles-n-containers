// Bundle src/main.ts + the pinned devcontainers/cli source into a single
// self-contained CJS file (node >= 22). Mirrors devcontainers/cli's own
// esbuild.js (quickjs.wasm inlining) and applies several source patch /
// transformations: inline quickjs wasm, allow devcontainer features from 
// external dirs (outside project path) and custom container image naming.
import * as esbuild from 'esbuild';
import * as fs from 'node:fs';

const quickjsPlugin = {
	name: 'inline quickjs.wasm',
	setup(build) {
		build.onLoad({ filter: /node_modules[\\/]pac-proxy-agent[\\/]dist[\\/]index\.js$/ }, async (args) => {
			const text = await fs.promises.readFile(args.path, 'utf8');
			const wasmRead = `readFile(new URL(import.meta.resolve('quickjs-wasi/quickjs.wasm')))`;
			if (!text.includes(wasmRead)) {
				throw new Error(`Could not patch quickjs.wasm loading in ${args.path}.`);
			}
			return {
				contents: `import quickjsWasmBinary from 'quickjs-wasi/quickjs.wasm';\n${text.replace(wasmRead, 'Promise.resolve(quickjsWasmBinary)')}`,
				loader: 'js',
			};
		});
	},
};

const absoluteFeaturePatch = {
	name: 'allow external feature path',
	setup(build) {
		build.onLoad({ filter: /containerFeaturesConfiguration\.ts$/ }, async (args) => {
			let text = await fs.promises.readFile(args.path, 'utf8');
			if (text.includes('PATCH(agent-runner)')) {
				return { contents: text, loader: 'ts' };
			}
			const oldBlock = `		// Fail on Absolute paths.
		if (path.isAbsolute(userFeature.userFeatureId)) {
			output.write('An Absolute path to a local feature is not allowed.', LogLevel.Error);
			return undefined;
		}

		// Local-path features are expected to be a sub-folder of the '$WORKSPACE_ROOT/.devcontainer' folder.
		if (!configPath) {
			output.write('A local feature requires a configuration path.', LogLevel.Error);
			return undefined;
		}
		const featureFolderPath = path.join(path.dirname(configPath), userFeature.userFeatureId);

		// Ensure we aren't escaping .devcontainer folder
		const parent = path.join(_workspaceRoot, '.devcontainer');
		const child = featureFolderPath;
		const relative = path.relative(parent, child);
		output.write(\`\${parent} -> \${child}:   Relative Distance = '\${relative}'\`, LogLevel.Trace);
		if (relative.indexOf('..') !== -1) {
			output.write(\`Local file path parse error. Resolved path must be a child of the .devcontainer/ folder.  Parsed: \${featureFolderPath}\`, LogLevel.Error);
			return undefined;
		}
`;
			const newBlock = `		// PATCH(agent-runner): allow an absolute feature dir (assembled from the repo cache)
		// instead of requiring it under <workspace>/.devcontainer.
		let featureFolderPath: string;
		if (path.isAbsolute(userFeature.userFeatureId)) {
			featureFolderPath = userFeature.userFeatureId;
		} else {
			// Local-path features are expected to be a sub-folder of the '$WORKSPACE_ROOT/.devcontainer' folder.
			if (!configPath) {
				output.write('A local feature requires a configuration path.', LogLevel.Error);
				return undefined;
			}
			featureFolderPath = path.join(path.dirname(configPath), userFeature.userFeatureId);

			// Ensure we aren't escaping .devcontainer folder
			const parent = path.join(_workspaceRoot, '.devcontainer');
			const child = featureFolderPath;
			const relative = path.relative(parent, child);
			output.write(\`\${parent} -> \${child}:   Relative Distance = '\${relative}'\`, LogLevel.Trace);
			if (relative.indexOf('..') !== -1) {
				output.write(\`Local file path parse error. Resolved path must be a child of the .devcontainer/ folder.  Parsed: \${featureFolderPath}\`, LogLevel.Error);
				return undefined;
			}
		}
`;
			if (!text.includes(oldBlock)) {
				throw new Error(`devcontainers/cli source transform failed (${args.path}); update the patch in build.mjs`);
			}
			text = text.replace(oldBlock, newBlock);
			return { contents: text, loader: 'ts' };
		});
	},
};

// Old agent image naming scheme: <prefix>/ai-ag-<harness>-<NAME>. The runner
// exports DC_AGENT_IMAGE_NAME; override upstream's `vsc-<basename>-<hash>`
// naming and drop the `-features` suffix on image-based configs.
const imageNamePatch = {
	name: 'agent image name',
	setup(build) {
		build.onLoad({ filter: /spec-node[\\/]utils\.ts$/ }, async (args) => {
			let text = await fs.promises.readFile(args.path, 'utf8');
			if (text.includes('PATCH(agent-runner)')) return { contents: text, loader: 'ts' };
			const oldCode = `export function getFolderImageName(params: ResolverParameters | DockerCLIParameters) {\n\tconst { cwd } = 'cwd' in params ? params : params.cliHost;`;
			const newCode = `export function getFolderImageName(params: ResolverParameters | DockerCLIParameters) {\n\t// PATCH(agent-runner): agent image name from the old naming scheme\n\tif (process.env.DC_AGENT_IMAGE_NAME) {\n\t\treturn process.env.DC_AGENT_IMAGE_NAME;\n\t}\n\tconst { cwd } = 'cwd' in params ? params : params.cliHost;`;
			if (!text.includes(oldCode)) {
				throw new Error(`devcontainers/cli getFolderImageName patch failed (${args.path}); update build.mjs`);
			}
			text = text.replace(oldCode, newCode);
			return { contents: text, loader: 'ts' };
		});
		build.onLoad({ filter: /spec-node[\\/]containerFeatures\.ts$/ }, async (args) => {
			let text = await fs.promises.readFile(args.path, 'utf8');
			if (text.includes('PATCH(agent-runner)')) return { contents: text, loader: 'ts' };
			const oldCode = "\tconst folderImageName = getFolderImageName(common);\n\tconst updatedImageName = `${imageName.startsWith(folderImageName) ? imageName : folderImageName}-features`;";
			const newCode = "\tconst folderImageName = getFolderImageName(common);\n\t// PATCH(agent-runner): exact agent image name (no -features suffix)\n\tconst updatedImageName = process.env.DC_AGENT_IMAGE_NAME || `${imageName.startsWith(folderImageName) ? imageName : folderImageName}-features`;";
			if (!text.includes(oldCode)) {
				throw new Error(`devcontainers/cli extendImage patch failed (${args.path}); update build.mjs`);
			}
			text = text.replace(oldCode, newCode);
			return { contents: text, loader: 'ts' };
		});
	},
};

await esbuild.build({
	bundle: true,
	platform: 'node',
	target: 'node22',
	format: 'cjs',
	entryPoints: ['src/main.ts'],
	outfile: 'runner.cjs',
	mainFields: ['module', 'main'],
	loader: { '.wasm': 'binary' },
	define: {
		'import.meta.url': '__importMetaUrl',
		'import.meta.resolve': '__importMetaResolve',
	},
	banner: {
		js: `const __importMetaUrl = require('url').pathToFileURL(__filename).href;
const __importMetaResolve = (specifier) => require('url').pathToFileURL(require.resolve(specifier)).href;`,
	},
	plugins: [quickjsPlugin, absoluteFeaturePatch, imageNamePatch],
});
